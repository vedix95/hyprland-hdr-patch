# hyprland-hdr-patch

> **Patch et installeur universel pour le support HDR 16-bit natif (`wl_shm` FP16 & UNORM16) dans Hyprland (Darktable 5.8+, Krita, Gamescope).**

[![Hyprland Discussion](https://img.shields.io/badge/Hyprland-Discussion%20%2317117-blue)](https://github.com/hyprwm/Hyprland/discussions/17117)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Platform: Arch / Omarchy](https://img.shields.io/badge/Platform-Arch%20%7C%20Omarchy-purple.svg)](https://archlinux.org)

---

## 🎯 Pourquoi ce patch ?

Avec la refonte majeure du pipeline d'affichage de **Darktable 5.8** ([PR #22953](https://github.com/darktable-org/darktable/pull/22953)), Darktable supporte désormais l'affichage HDR natif sous Wayland via des sous-surfaces synchronisées négociées en demi-flottant FP16 linéaire BT.2020 (`WL_SHM_FORMAT_ABGR16161616F`).

Par défaut, Hyprland n'expose que 6 formats entiers 8 et 10-bit dans sa table `wl_shm` (`src/protocols/core/Shm.cpp`) :
1. Darktable détecte `half_float shm: 0` et se replie sur un affichage SDR 8-bit Cairo terne.
2. Si le format 16-bit est forcé, Hyprland tue Darktable avec une erreur de protocole :
   `[wl_display#1.error(nil, 0, "Format invalid")] (code 0: WL_SHM_ERROR_INVALID_FORMAT)`.

Pourtant, le moteur interne de rendu de Hyprland (`hyprgraphics`) supporte **déjà nativement** `GL_RGBA16F` et `GL_HALF_FLOAT` !

Ce projet fournit le patch complet et un script d'installation automatique pour n'importe quelle machine Arch Linux ou Omarchy.

---

## 🛠 Ce que fait le patch

1. **`src/protocols/core/Shm.cpp`** :
   Expose l'ensemble des 6 formats 16-bit gérés par `hyprgraphics` dans `supportedShmFourccFormats` :
   * **Demi-flottant (FP16)** : `DRM_FORMAT_XRGB16161616F`, `DRM_FORMAT_ARGB16161616F`, `DRM_FORMAT_XBGR16161616F`, `DRM_FORMAT_ABGR16161616F` (`AB4H` - Darktable).
   * **Entier (UNORM16)** : `DRM_FORMAT_XBGR16161616`, `DRM_FORMAT_ABGR16161616` (`AB48`).
2. **`src/helpers/Format.cpp`** :
   Ajoute les correspondances alpha dans `NFormatUtils::alphaFormat` pour les formats 16-bit (`XBGR16161616F -> ABGR16161616F`, etc.) évitant tout échec lors des transitions de transparence.

---

## 🚀 Installation rapide (One-liner)

Pour installer et patcher Hyprland sur votre machine en une seule commande :

```bash
git clone https://github.com/vedix95/hyprland-hdr-patch.git /tmp/hyprland-hdr-patch && /tmp/hyprland-hdr-patch/install.sh
```

---

## 🔍 Vérification

Pour vérifier si votre binaire Hyprland actuel supporte le HDR 16-bit :

```bash
./install.sh --check
```
Ou directement en ligne de commande :
```bash
strings /usr/bin/Hyprland | grep "AB4H"
```

Pour vérifier avec Darktable :
```bash
darktable -d control
```
Vous devez voir dans les logs :
```text
[presenter wayland] main window: linear BT.2020, FP16 shm, relative intent, headroom 3.5...
[presenter] main window: native
```

---

## 🔄 Automatisation Omarchy (Post-Update Hook)

Sur **Omarchy**, le script installe automatiquement un hook dans :
`~/.config/omarchy/hooks/post-update.d/rebuild-hyprland-hdr.sh`

À chaque mise à jour du système (`omarchy update` ou `omarchy up`), le hook vérifie si Hyprland est toujours patché. S'il a été écrasé par un paquet upstream non-patché, il le recompile et le réinstalle automatiquement.

---

## 📄 Licence

MIT License - voir [LICENSE](LICENSE).
Suivi amont : [Hyprland Discussion #17117](https://github.com/hyprwm/Hyprland/discussions/17117)
