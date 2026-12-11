#!/bin/bash
# Installeur de Pokemon Carbon (19/11/2026, revu le 10/12/2026 : jeu de 2 Go ; 11/12/2026 : PATCHS). Chez un joueur :
#   curl -fsSL https://raw.githubusercontent.com/antalrocton/pokemon-carbon-jeu/main/installer.sh | bash
# Installe ou met a jour le jeu en gardant les sauvegardes (Saves, avec Saves/carbon/cle_signature) et les reglages
# du launcher (multijoueur/launcher/donnees : pseudo, perso, sauvegardes des invites chez l'hote).
# Patchs : la derniere Release a version.txt, base.txt et patch.zip (fichiers changes depuis la base, cumulatif).
#   - jeu installe entre la base et la derniere version : on ne telecharge que patch.zip (quelques Mo) ;
#     les fichiers remplaces sont gardes a part et remis si quelque chose rate ; chaque fichier est verifie (sha256).
#   - pas de jeu, ou jeu plus vieux que la base : gros zip de la Release v<base>, puis le patch par-dessus.
#   - pas de base.txt (anciennes Releases) : gros zip de la derniere Release, comme avant.
# Regle : tant que les sauvegardes ne sont pas remises dans le nouveau jeu, l'ancien dossier n'est jamais touche.
# Tests seulement : CARBON_ZIP_LOCAL=<zip>, CARBON_PATCH_LOCAL=<patch.zip>, CARBON_VERSION_NET, CARBON_BASE_NET
#                   (pas de telechargement), CARBON_NE_PAS_LANCER=1, CARBON_PLACE_MIN_KO,
#                   CARBON_RECHERCHE="dossier1:dossier2" (ou chercher l'ancien jeu), CARBON_DEST_DEFAUT=<dossier>.
# Tout est dans main(), appelee a la derniere ligne : bash lit le script en entier avant d'agir (curl | bash).

main() {
  set -u
  local DEPOT="https://github.com/antalrocton/pokemon-carbon-jeu/releases"
  local DERNIERE="$DEPOT/latest/download"
  local NOM="Pokemon Carbon"
  local DATE; DATE="$(date '+%Y-%m-%d %Hh%M')"
  TMP=""

  dire() { printf '%s\n' "$*"; }
  stop() { dire ""; dire "Probleme : $*"; dire "Rien n'a ete efface : ton ancien jeu et tes sauvegardes sont intacts."; [ -n "${TMP:-}" ] && rm -rf "$TMP"; exit 1; }
  version_de() { sed -n 's/.*"gameVersion": *\([0-9]*\).*/\1/p' "$1/Data/configs/infos_config.json" 2>/dev/null; }

  # Recupere patch.zip et le decompresse dans $TMP/p
  prendre_patch() {
    if [ -n "${CARBON_PATCH_LOCAL:-}" ]; then
      cp "$CARBON_PATCH_LOCAL" "$TMP/patch.zip" || stop "patch local introuvable."
    else
      dire "Telechargement de la mise a jour (petit fichier)..."
      curl -fL --progress-bar -o "$TMP/patch.zip" "$DERNIERE/patch.zip" || stop "le telechargement a echoue (connexion Internet ?). Recolle la commande pour reessayer."
    fi
    rm -rf "$TMP/p"; ditto -x -k "$TMP/patch.zip" "$TMP/p" 2>/dev/null || stop "la mise a jour telechargee est abimee. Recolle la commande pour reessayer."
    rm -f "$TMP/patch.zip"
    local P="$TMP/p"
    [ -f "$P/info.txt" ] && [ -f "$P/manifeste.txt" ] && [ -f "$P/supprimer.txt" ] || stop "la mise a jour telechargee n'est pas la bonne."
    grep -qx "version=$V_NET" "$P/info.txt" && grep -qx "base=$B_NET" "$P/info.txt" || stop "la mise a jour ne correspond pas a la derniere version. Recolle la commande dans quelques minutes."
    # Jamais de chemin dangereux ni de fichier personnel dans un patch
    if cut -c67- "$P/manifeste.txt" | cat - "$P/supprimer.txt" | grep -qE '(^|/)\.\.(/|$)|^/|^Saves(/|$)|^multijoueur/launcher/donnees(/|$)'; then
      stop "la mise a jour contient un chemin interdit."
    fi
  }

  # Applique $TMP/p sur le dossier $1. Tout ce qui est remplace ou enleve est garde dans $TMP/retour et remis si ca rate.
  appliquer_patch() {
    local CIBLE="$1" P="$TMP/p" R="$TMP/retour" h rel
    rm -rf "$R"; mkdir -p "$R"; : > "$TMP/nouveaux"
    annuler() {
      ditto "$R" "$CIBLE" 2>/dev/null
      while IFS= read -r rel; do [ -n "$rel" ] && rm -f "$CIBLE/$rel"; done < "$TMP/nouveaux"
      stop "$1"
    }
    while read -r h rel; do
      [ -n "$rel" ] || continue
      if [ -e "$CIBLE/$rel" ]; then
        mkdir -p "$R/$(dirname "$rel")" && cp -p "$CIBLE/$rel" "$R/$rel" || annuler "impossible de mettre l'ancien fichier de cote ($rel)."
      else
        printf '%s\n' "$rel" >> "$TMP/nouveaux"
      fi
    done < "$P/manifeste.txt"
    while IFS= read -r rel; do
      [ -n "$rel" ] && [ -e "$CIBLE/$rel" ] || continue
      mkdir -p "$R/$(dirname "$rel")" && mv "$CIBLE/$rel" "$R/$rel" || annuler "impossible d'enlever un ancien fichier ($rel)."
    done < "$P/supprimer.txt"
    if [ -d "$P/$NOM" ]; then
      ditto "$P/$NOM" "$CIBLE" || annuler "impossible de copier la mise a jour (est-ce que le jeu est ouvert ? ferme-le et recolle la commande)."
    fi
    ( cd "$CIBLE" && shasum -a 256 -c --quiet "$P/manifeste.txt" >/dev/null 2>&1 ) || annuler "un fichier de la mise a jour est mal copie."
    rm -f "$CIBLE/Data/Studio/psdk.dat"   # le jeu le refait au lancement, avec les nouvelles donnees
    chmod +x "$CIBLE/Jouer.command" 2>/dev/null
  }

  dire "=== Pokemon Carbon : installation ==="
  [ "$(uname -s)" = Darwin ] || stop "ce jeu marche seulement sur Mac."
  [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] || stop "il faut un Mac avec une puce Apple (M1, M2, M3, M4). Les Mac Intel ne marchent pas."

  # 1. Ancien jeu ? (dossier "Pokemon Carbon" qui contient Jouer.command ; s'il y en a plusieurs : celui joue le plus recemment)
  dire "Je cherche si le jeu est deja installe (le Mac peut demander l'acces a des dossiers : clique OK)..."
  local ANCIEN="" meilleur=0 j d t
  local IFS_AVANT="$IFS"; IFS=':'
  local DOSSIERS=(${CARBON_RECHERCHE:-$HOME/Downloads:$HOME/Desktop:$HOME/Documents:$HOME/Applications})
  IFS="$IFS_AVANT"
  for d in "${DOSSIERS[@]}"; do
    [ -d "$d" ] || continue
    while IFS= read -r j; do
      t="$(dirname "$j")"
      case "$t" in *"$NOM"*) ;; *) continue ;; esac
      local m; m=$(stat -f %m "$t/Saves" 2>/dev/null || stat -f %m "$t")
      [ "$m" -gt "$meilleur" ] && { meilleur=$m; ANCIEN="$t"; }
    done < <(find "$d" -maxdepth 4 -name Jouer.command -not -path '*/.Trash/*' -not -path '*/.pokemon-carbon-installation*' 2>/dev/null)
  done

  local DEST PARENT
  if [ -n "$ANCIEN" ]; then
    DEST="$ANCIEN"; dire "Jeu trouve : je le mets a jour au meme endroit, en gardant tes sauvegardes."
  else
    DEST="${CARBON_DEST_DEFAUT:-$HOME/Applications}/$NOM"; dire "Premiere installation : le jeu ira dans ton dossier Applications personnel."
  fi
  PARENT="$(dirname "$DEST")"
  mkdir -p "$PARENT" || stop "impossible de creer le dossier du jeu."

  # Versions : derniere publiee (version.txt) et base des patchs (base.txt ; vide = pas de patch, gros zip comme avant)
  local V_LOC=""
  [ -n "$ANCIEN" ] && V_LOC=$(version_de "$ANCIEN")
  V_NET=${CARBON_VERSION_NET-$(curl -fsSL "$DERNIERE/version.txt" 2>/dev/null | tr -dc '0-9')}
  B_NET=${CARBON_BASE_NET-$(curl -fsSL "$DERNIERE/base.txt" 2>/dev/null | tr -dc '0-9')}

  if [ -n "$V_LOC" ] && [ "$V_LOC" = "$V_NET" ]; then
    dire "Ton jeu est deja a jour (version $V_LOC). Je le lance."
    [ "${CARBON_NE_PAS_LANCER:-}" = 1 ] || open "$ANCIEN/Jouer.command"
    exit 0
  fi

  # 2a. Petite mise a jour : seulement les fichiers changes
  if [ -n "$V_LOC" ] && [ -n "$B_NET" ] && [ -n "$V_NET" ] && [ "$V_LOC" -ge "$B_NET" ] && [ "$V_LOC" -lt "$V_NET" ]; then
    if pgrep -f "$ANCIEN" >/dev/null 2>&1; then stop "le jeu ou le launcher est ouvert : ferme-le puis recolle la commande."; fi
    dire "Mise a jour de la version $V_LOC a la version $V_NET."
    TMP="$(mktemp -d "$PARENT/.pokemon-carbon-installation.XXXXXX")" || stop "impossible de creer un dossier temporaire."
    prendre_patch
    appliquer_patch "$ANCIEN"
    rm -rf "$TMP"; TMP=""
    dire ""
    dire "C'est a jour (version $(version_de "$ANCIEN")). Tes sauvegardes n'ont pas ete touchees."
    if [ "${CARBON_NE_PAS_LANCER:-}" != 1 ]; then dire "Lancement du jeu..."; open "$ANCIEN/Jouer.command"; fi
    exit 0
  fi

  # 2b. Jeu complet. Place libre : le zip + le jeu decompresse (environ 4 Go en tout, plus une marge)
  local libre; libre=$(df -k "$PARENT" | awk 'NR==2 {print $4}')
  [ "${libre:-0}" -gt "${CARBON_PLACE_MIN_KO:-6000000}" ] || stop "il faut au moins 6 Go de libre sur le Mac."

  # Telechargement et decompression a cote, dans un dossier cache (meme disque : remplacement instantane)
  TMP="$(mktemp -d "$PARENT/.pokemon-carbon-installation.XXXXXX")" || stop "impossible de creer un dossier temporaire."
  local GROS="$DERNIERE/PokemonCarbon.zip"
  [ -n "$B_NET" ] && GROS="$DEPOT/download/v$B_NET/PokemonCarbon.zip"
  if [ -n "${CARBON_ZIP_LOCAL:-}" ]; then
    cp "$CARBON_ZIP_LOCAL" "$TMP/jeu.zip" || stop "zip local introuvable."
  else
    dire "Telechargement du jeu (plus d'1 Go, quelques minutes)..."
    curl -fL --progress-bar -o "$TMP/jeu.zip" "$GROS" || stop "le telechargement a echoue (connexion Internet ?). Recolle la commande pour reessayer."
  fi
  dire "Decompression..."
  ditto -x -k "$TMP/jeu.zip" "$TMP/x" 2>/dev/null || stop "le fichier telecharge est abime. Recolle la commande pour reessayer."
  rm -f "$TMP/jeu.zip"
  local NEUF="$TMP/x/$NOM"
  [ -f "$NEUF/Jouer.command" ] && [ -d "$NEUF/moteur" ] || stop "le fichier telecharge n'est pas le bon."
  xattr -cr "$NEUF" 2>/dev/null; chmod -R u+w "$NEUF" 2>/dev/null
  # Base plus vieille que la derniere version : le patch par-dessus, avant de toucher a quoi que ce soit
  if [ -n "$B_NET" ] && [ -n "$V_NET" ] && [ "$(version_de "$NEUF")" != "$V_NET" ]; then
    prendre_patch
    appliquer_patch "$NEUF"
  fi

  # 3. Sauvegardes : copie de secours a cote du jeu, puis copie dans le nouveau jeu (verifiees)
  if [ -n "$ANCIEN" ]; then
    local SECOURS="$PARENT/$NOM - sauvegardes $DATE"
    mkdir -p "$SECOURS" || stop "impossible de faire la copie de secours des sauvegardes."
    if [ -d "$ANCIEN/Saves" ]; then
      cp -Rp "$ANCIEN/Saves" "$SECOURS/Saves" && diff -rq "$ANCIEN/Saves" "$SECOURS/Saves" >/dev/null || stop "la copie de secours des sauvegardes a echoue."
      rm -rf "$NEUF/Saves"; cp -Rp "$ANCIEN/Saves" "$NEUF/Saves" && diff -rq "$ANCIEN/Saves" "$NEUF/Saves" >/dev/null || stop "impossible de remettre les sauvegardes dans le nouveau jeu."
    fi
    local DON="multijoueur/launcher/donnees"
    if [ -d "$ANCIEN/$DON" ]; then
      mkdir -p "$SECOURS/$DON"
      cp -Rp "$ANCIEN/$DON/." "$SECOURS/$DON/" || stop "la copie de secours des reglages du launcher a echoue."
      rm -rf "$NEUF/$DON"; cp -Rp "$ANCIEN/$DON" "$NEUF/$DON" && diff -rq "$ANCIEN/$DON" "$NEUF/$DON" >/dev/null || stop "impossible de remettre les reglages du launcher."
    fi
    dire "Sauvegardes gardees (copie de secours : dossier \"$NOM - sauvegardes $DATE\" a cote du jeu)."
  fi

  # 4. Remplacement : l'ancien est renomme (pas efface), le neuf prend sa place ; l'ancien n'est efface qu'a la fin
  local VIEUX="$TMP/ancien"
  if [ -n "$ANCIEN" ]; then
    mv "$ANCIEN" "$VIEUX" || stop "impossible de remplacer l'ancien jeu (est-il encore ouvert ? ferme-le et recolle la commande)."
    if ! mv "$NEUF" "$DEST"; then mv "$VIEUX" "$ANCIEN"; stop "impossible de mettre le nouveau jeu en place."; fi
  else
    [ -e "$DEST" ] && stop "un dossier \"$NOM\" existe deja dans Applications sans Jouer.command : deplace-le puis recolle la commande."
    mv "$NEUF" "$DEST" || stop "impossible de mettre le jeu en place."
  fi
  xattr -cr "$DEST" 2>/dev/null; chmod -R u+w "$DEST" 2>/dev/null; chmod +x "$DEST/Jouer.command" 2>/dev/null
  rm -rf "$TMP"; TMP=""

  local V; V=$(version_de "$DEST")
  dire ""
  dire "C'est installe (version ${V:-?}). Dossier du jeu : ${DEST/#$HOME/ton dossier de depart}"
  dire "Les fois suivantes : double-clic sur Jouer.command dans ce dossier, ou recolle la meme commande."
  if [ "${CARBON_NE_PAS_LANCER:-}" != 1 ]; then
    dire "Lancement du jeu..."
    open "$DEST/Jouer.command"
  fi
}

main "$@"
