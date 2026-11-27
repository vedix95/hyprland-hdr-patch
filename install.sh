#!/usr/bin/env bash
# ==============================================================================
# hyprland-hdr-patch : Universal 16-bit HDR installer & auto-rebuilder
# Enables native FP16 (ABGR16161616F) and UNORM16 in wl_shm for Darktable 5.8+
# Works on Arch Linux, Omarchy, and Arch-based distributions.
# ==============================================================================

set -euo pipefail

GREEN="\033[92m"
RED="\033[91m"
YELLOW="\033[93m"
CYAN="\033[96m"
BOLD="\033[1m"
RESET="\033[0m"

REPO_URL="https://gitlab.archlinux.org/archlinux/packaging/packages/hyprland.git"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCH_FILE="${SCRIPT_DIR}/patches/hdr-16bit-formats.patch"
BUILD_DIR="${HOME}/.local/share/hyprland-hdr-build"

echo -e "\n${BOLD}${CYAN}=== Hyprland HDR 16-bit Patch Installer ===${RESET}"

# 1. Vérification du support actuel
is_patched() {
    if [[ -x /usr/bin/Hyprland ]] && strings /usr/bin/Hyprland 2>/dev/null | grep -q "AB4H"; then
        return 0
    else
        return 1
    fi
}

if [[ "${1:-}" == "--check" ]]; then
    if is_patched; then
        echo -e "${GREEN}✔ Hyprland est déjà patché avec le support HDR 16-bit (AB4H détecté).${RESET}"
        exit 0
    else
        echo -e "${YELLOW}✖ Hyprland N'EST PAS patché (aucun format 16-bit shm).${RESET}"
        exit 1
    fi
fi

if is_patched && [[ "${1:-}" != "--force" ]]; then
    echo -e "${GREEN}✔ Hyprland contient déjà le support HDR 16-bit (AB4H / FP16).${RESET}"
    echo -e "Utilisez ${BOLD}--force${RESET} pour forcer une recompilation."
    exit 0
fi

# 2. Vérification des outils nécessaires
echo -e "${CYAN}➜ Vérification des dépendances...${RESET}"
MISSING_PKGS=()
for cmd in git makepkg pacman; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        MISSING_PKGS+=("$cmd")
    fi
done

if (( ${#MISSING_PKGS[@]} > 0 )); then
    echo -e "${RED}✖ Outils manquants : ${MISSING_PKGS[*]}${RESET}"
    echo "Installez base-devel et git avec : sudo pacman -S --needed base-devel git"
    exit 1
fi

# 3. Préparation du répertoire de build
echo -e "${CYAN}➜ Préparation du code source...${RESET}"
mkdir -p "$BUILD_DIR"
cd "$BUILD_DIR"

if [[ -d .git ]]; then
    echo "Mise à jour du dépôt de packaging Arch..."
    git fetch origin
    git reset --hard origin/main
else
    echo "Clonage du dépôt de packaging Arch..."
    git clone "$REPO_URL" .
fi

# Récupérer le patch
if [[ -f "$PATCH_FILE" ]]; then
    cp "$PATCH_FILE" ./hdr-16bit-formats.patch
else
    echo "Téléchargement du patch..."
    curl -fsSL "https://raw.githubusercontent.com/vedix95/hyprland-hdr-patch/main/patches/hdr-16bit-formats.patch" -o ./hdr-16bit-formats.patch
fi

PATCH_HASH=$(sha256sum hdr-16bit-formats.patch | awk '{print $1}')

# 4. Modification du PKGBUILD
echo -e "${CYAN}➜ Configuration du PKGBUILD...${RESET}"
# Augmenter pkgrel pour s'assurer qu'il prime sur les dépôts officiels
CURRENT_PKGREL=$(grep -E "^pkgrel=" PKGBUILD | cut -d'=' -f2)
NEW_PKGREL=$(( CURRENT_PKGREL + 10 ))
sed -i -E "s/^pkgrel=.*/pkgrel=${NEW_PKGREL}/" PKGBUILD

# Insérer le patch dans source=() si non présent
if ! grep -q "hdr-16bit-formats.patch" PKGBUILD; then
    sed -i -E 's/(source=\([^)]*)/\1\n        "hdr-16bit-formats.patch"/' PKGBUILD
    sed -i -E "s/(sha256sums=\([^)]*)/\1\n            '${PATCH_HASH}'/" PKGBUILD
    # Appliquer le patch dans prepare()
    sed -i -E 's/(cd "\$_archive")/\1\n\tpatch -Np1 -i "\$srcdir\/hdr-16bit-formats.patch"/' PKGBUILD
fi

# 5. Compilation
echo -e "\n${BOLD}${CYAN}➜ Compilation de Hyprland avec le patch HDR (makepkg)...${RESET}"
rm -rf src/ pkg/ *.pkg.tar.zst 2>/dev/null || true
makepkg -s --noconfirm

# 6. Installation
echo -e "\n${BOLD}${CYAN}➜ Installation des paquets générés...${RESET}"
sudo pacman -U --noconfirm hyprland-*.pkg.tar.zst hyprpm-*.pkg.tar.zst

# 7. Intégration du hook automatique Omarchy (si présent)
if [[ -d "${HOME}/.config/omarchy" ]]; then
    echo -e "\n${CYAN}➜ Détection d'Omarchy : installation du hook post-update automatique...${RESET}"
    mkdir -p "${HOME}/.config/omarchy/hooks/post-update.d"
    HOOK_TARGET="${HOME}/.config/omarchy/hooks/post-update.d/rebuild-hyprland-hdr.sh"

    cat << 'EOF' > "$HOOK_TARGET"
#!/usr/bin/env bash
# Omarchy Post-Update Hook: Hyprland HDR 16-bit persistence
set -e
if [[ -x /usr/bin/Hyprland ]] && strings /usr/bin/Hyprland 2>/dev/null | grep -q "AB4H"; then
    exit 0
fi
echo "[Omarchy Hook] Hyprland n'est plus patché HDR après mise à jour. Réapplication..."
if [[ -f "${HOME}/.local/share/hyprland-hdr-build/install.sh" ]]; then
    "${HOME}/.local/share/hyprland-hdr-build/install.sh" --force
elif command -v hyprland-hdr-patch >/dev/null 2>&1; then
    hyprland-hdr-patch --force
fi
EOF
    chmod +x "$HOOK_TARGET"
    echo -e "${GREEN}✔ Hook Omarchy installé dans ${HOOK_TARGET}${RESET}"
fi

echo -e "\n${BOLD}${GREEN}✔ Installation terminée avec succès !${RESET}"
echo -e "Hyprland supporte désormais les formats HDR 16-bit (ABGR16161616F FP16 & UNORM16)."
echo -e "Déconnectez-vous et reconnectez-vous à votre session Hyprland pour charger le binaire."
