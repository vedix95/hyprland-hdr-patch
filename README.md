# Hyprland HDR 16-bit Patch (`wl_shm` FP16 & UNORM16)

> **Explication technique et correctif universel pour débloquer l'affichage HDR natif dans Darktable 5.8+, Krita et les applications créatives sous Hyprland.**

---

## 🧐 Pourquoi ce projet ? Le mystère expliqué

### Le constat initial
Sur un écran OLED compatible HDR (par exemple une dalle Samsung 2.8K 120Hz configurée en 10-bit sous Hyprland) :
* **`mpv`** (`--vo=gpu-next`) lit des vidéos HDR10 sans encombre.
* **`vkdt`** (workflow photo Vulkan) négocie immédiatement une swapchain `A2R10G10B10` en espace colorimétrique `HDR10 ST2084`.
* **Darktable 5.8**, en revanche :
  * Soit se replie silencieusement sur un affichage SDR 8-bit terne (via Cairo) : `[presenter wayland] half float shm: 0`.
  * Soit **plante violemment** dès l'ouverture d'une photo avec une erreur fatale de protocole Wayland :
    ```text
    [wl_display#1.error(nil, 0, "Format invalid")]
    Error 71 (Erreur de protocole)
    ```

---

## 🔬 Analyse en profondeur : Pourquoi Darktable échouait ?

### 1. GPU direct (`linux-dmabuf`) vs Mémoire partagée (`wl_shm`)
Pour comprendre la différence entre `mpv`/`vkdt` et `Darktable`, il faut observer comment chaque application transmet ses images au compositeur Wayland :

```
┌────────────────────────────────────────────────────────┐
│  mpv / vkdt (Vulkan & GPU)                             │
│  Texture GPU ──> zwp_linux_dmabuf_v1 ──> Hyprland DRM   │
│  (Tous les formats du pilote Mesa/AMD sont supportés) │
└────────────────────────────────────────────────────────┘

┌────────────────────────────────────────────────────────┐
│  Darktable 5.8 (GTK3 & CPU/OpenCL)                     │
│  Pixelpipe RAW ──> wl_shm (mmap FP16) ──> Hyprland     │
│  (Bloqué par la table statique de formats wl_shm !)    │
└────────────────────────────────────────────────────────┘
```

* **`mpv` et `vkdt`** manipulent des textures matérielles sur la carte graphique via le protocole `linux-dmabuf` ou Vulkan WSI. Hyprland interroge directement le pilote GPU (Mesa / RADV), qui supporte nativement le demi-flottant FP16 et le 10-bit.
* **Darktable** est développé avec la boîte à outils **GTK3**. GTK3 ne permet pas de créer facilement des sous-surfaces matérielles `linux-dmabuf`.
* Pour apporter le support HDR sans attendre une réécriture complète en GTK4, l'architecte de Darktable ([PR #22953](https://github.com/darktable-org/darktable/pull/22953)) a conçu un affichage par **sous-surface synchronisée via `wl_shm`** :
  * Le pipeline de traitement RAW écrit les pixels calculés en **BT.2020 Linéaire demi-flottant FP16** (`WL_SHM_FORMAT_ABGR16161616F`, 8 octets par pixel) directement dans une zone mémoire partagée POSIX `mmap`.
  * L'espace colorimétrique et la luminance maximale (*headroom*) sont déclarés au compositeur via le protocole standard `color-management-v1`.

### 2. Le verrou au cœur de Hyprland
Dans le code source de Hyprland (`src/protocols/core/Shm.cpp`), la liste des formats annoncés aux clients `wl_shm` était codée en dur avec un commentaire sans équivoque :
```cpp
// send a few supported formats. No need for any other I think?
static const std::array<DRMFormat, 6> supportedShmFourccFormats = {
    DRM_FORMAT_XBGR8888, DRM_FORMAT_ABGR8888,
    DRM_FORMAT_XRGB2101010, DRM_FORMAT_ARGB2101010,
    DRM_FORMAT_XBGR2101010, DRM_FORMAT_ABGR2101010,
};
```
Hyprland ne déclarait que des formats entiers 8 bits et 10 bits !

Lorsque Darktable démarre :
1. Il interroge la liste des formats `wl_shm`.
2. Ne trouvant pas `ABGR16161616F` (`AB4H`) ni `ABGR161616` (`AB48`), il constate l'absence de support 16-bit.
3. Si le client tente d'allouer un tampon 16-bit, Hyprland le rejette avec `WL_SHM_ERROR_INVALID_FORMAT ("Format invalid")`, ce qui ferme brutalement l'application.

### 3. L'ironie : Hyprgraphics supporte déjà le 16-bit !
Le moteur de rendu interne de Hyprland (`hyprgraphics/src/egl/Egl.cpp`) possède déjà toute la tuyauterie OpenGL nécessaire pour convertir ces tampons en textures GPU :
* `DRM_FORMAT_ABGR16161616F` ➔ `GL_RGBA16F` / `GL_HALF_FLOAT` (RGBA)
* `DRM_FORMAT_XBGR16161616F` ➔ `GL_RGBA16F` / `GL_HALF_FLOAT` (RGB1)
* `DRM_FORMAT_ARGB16161616F` ➔ `GL_RGBA16F` / `GL_HALF_FLOAT` (BGRA)
* `DRM_FORMAT_XRGB16161616F` ➔ `GL_RGBA16F` / `GL_HALF_FLOAT` (BGR1)
* `DRM_FORMAT_ABGR16161616`  ➔ `GL_RGBA16UI` / `GL_UNSIGNED_SHORT`

Il ne manquait que l'autorisation au niveau du protocole `wl_shm` et la table de correspondances d'alpha.

---

## 💡 Pourquoi Darktable utilise `ext_linear` et non `PQ` (ST2084) ?

Une question fréquente est : *« Pourquoi Darktable n'envoie-t-il pas directement une courbe PQ à l'écran ? »*

1. **Pipeline Scene-Referred** : Darktable effectue tous ses calculs de lumière en valeurs physiques réelles (flottant linéaire, où 1.0 = blanc de référence, et les hautes lumières montent au-delà : 2.0, 3.5, etc.).
2. **Architecture Wayland moderne** :
   * L'application créative envoie son image en **flottant linéaire BT.2020 (`ext_linear`)**.
   * **C'est Hyprland (le compositeur) qui se charge d'appliquer la courbe PQ ST2084 de votre écran OLED** lors de la composition finale.
3. **Qualité d'image optimale** : Si Darktable encodait en PQ en interne, Hyprland devrait décoder le PQ en linéaire pour le mixer avec l'interface graphique (sRGB), puis ré-encoder en PQ pour la dalle. Cette double conversion détériorerait la dynamique et provoquerait des bandes de couleur (*banding*).

---

## 🛠 Ce que fait ce correctif

Le patch modifie deux fichiers clés dans Hyprland :

### 1. `src/protocols/core/Shm.cpp`
Étend la liste `supportedShmFourccFormats` de 6 à **12 formats**, débloquant tous les formats 16-bit gérés par `hyprgraphics` :
```diff
--- a/src/protocols/core/Shm.cpp
+++ b/src/protocols/core/Shm.cpp
@@ -222,8 +222,12 @@ void CWLSHMProtocol::bindManager(wl_client* client, void* data, uint32_t ver, u
         m_shmFormats.push_back(WL_SHM_FORMAT_ARGB8888);
         m_shmFormats.push_back(WL_SHM_FORMAT_XRGB8888);
 
-        static const std::array<DRMFormat, 6> supportedShmFourccFormats = {
+        static const std::array<DRMFormat, 12> supportedShmFourccFormats = {
             DRM_FORMAT_XBGR8888, DRM_FORMAT_ABGR8888, DRM_FORMAT_XRGB2101010, DRM_FORMAT_ARGB2101010, DRM_FORMAT_XBGR2101010, DRM_FORMAT_ABGR2101010,
+            /* 16-bit Float formats (HDR) */
+            DRM_FORMAT_XRGB16161616F, DRM_FORMAT_ARGB16161616F, DRM_FORMAT_XBGR16161616F, DRM_FORMAT_ABGR16161616F,
+            /* 16-bit Integer formats (UNORM16) */
+            DRM_FORMAT_XBGR16161616, DRM_FORMAT_ABGR16161616,
         };
```

### 2. `src/helpers/Format.cpp`
Ajoute les associations transparentes/opaques manquantes dans `NFormatUtils::alphaFormat` pour éviter tout échec de rendu lors des mélanges avec canal alpha :
```diff
--- a/src/helpers/Format.cpp
+++ b/src/helpers/Format.cpp
@@ -173,6 +173,9 @@ DRMFormat NFormatUtils::alphaFormat(DRMFormat prevFormat) {
         case DRM_FORMAT_XBGR2101010: return DRM_FORMAT_ABGR2101010;
         case DRM_FORMAT_RGBX1010102: return DRM_FORMAT_RGBA1010102;
         case DRM_FORMAT_BGRX1010102: return DRM_FORMAT_BGRA1010102;
+        case DRM_FORMAT_XRGB16161616F: return DRM_FORMAT_ARGB16161616F;
+        case DRM_FORMAT_XBGR16161616F: return DRM_FORMAT_ABGR16161616F;
+        case DRM_FORMAT_XBGR16161616: return DRM_FORMAT_ABGR16161616;
         default: return 0;
     }
 }
```

---

## 🚀 Installation

### Méthode 1 : Commande unique (Automatique)
Sur Arch Linux, Omarchy ou toute distribution dérivée d'Arch :

```bash
git clone https://github.com/vedix95/hyprland-hdr-patch.git /tmp/hyprland-hdr-patch
cd /tmp/hyprland-hdr-patch
./install.sh
```

Le script :
1. Récupère les sources officielles du paquet Hyprland.
2. Applique le patch sur `Shm.cpp` et `Format.cpp`.
3. Compile et installe les paquets `hyprland` et `hyprpm`.
4. Si vous utilisez **Omarchy**, il configure automatiquement le hook de persistance.

---

## 🔄 Persistance sous Omarchy (`post-update hook`)

Sur **Omarchy**, une mise à jour système classique (`omarchy update` ou `omarchy up`) pourrait écraser votre compositeur avec la version des dépôts non patchée.

Ce projet installe automatiquement un script de vérification dans :
`~/.config/omarchy/hooks/post-update.d/rebuild-hyprland-hdr.sh`

À chaque mise à jour système :
1. Le hook vérifie la présence du symbole `AB4H` dans `/usr/bin/Hyprland`.
2. S'il a été remplacé par une version standard, il recompile et réapplique automatiquement le patch sans intervention de votre part.

---

## 🔎 Commandes de diagnostic

### 1. Vérifier si Hyprland est patché
```bash
./install.sh --check
# ou manuellement :
strings /usr/bin/Hyprland | grep "AB4H"
```

### 2. Valider l'affichage HDR dans Darktable
Lancez Darktable avec le canal de débogage activé :
```bash
darktable -d control
```
Vérifiez dans la console :
```text
[presenter wayland] main window: linear BT.2020, FP16 shm, relative intent, headroom 3.5...
[presenter] main window: native
```

---

## 🌐 Liens et discussions
* **Discussion officielle Hyprland** : [#17117](https://github.com/hyprwm/Hyprland/discussions/17117)
* **Suggestion Omarchy** : [#20388](https://github.com/omacom/omarchy/discussions/20388)
* **Pull Request Darktable Display Overhaul** : [#22953](https://github.com/darktable-org/darktable/pull/22953)
