#!/bin/bash
# Installeur de Pokemon Carbon (19/11/2026, revu le 10/12/2026 : jeu de 2 Go). Chez un joueur, dans Terminal :
#   curl -fsSL https://raw.githubusercontent.com/antalrocton/pokemon-carbon-jeu/main/installer.sh | bash
# Installe ou met a jour le jeu en gardant les sauvegardes (Saves, avec Saves/carbon/cle_signature) et les reglages
# du launcher (multijoueur/launcher/donnees : pseudo, perso, sauvegardes des invites chez l'hote).
# Regle : tant que les sauvegardes ne sont pas remises dans le nouveau jeu, l'ancien dossier n'est jamais touche.
# Tests seulement : CARBON_ZIP_LOCAL=<zip> (pas de telechargement), CARBON_NE_PAS_LANCER=1, CARBON_PLACE_MIN_KO,
#                   CARBON_RECHERCHE="dossier1:dossier2" (ou chercher l'ancien jeu), CARBON_DEST_DEFAUT=<dossier>.
# Tout est dans main(), appelee a la derniere ligne : bash lit le script en entier avant d'agir (curl | bash).

main() {
  set -u
  local DEPOT="https://github.com/antalrocton/pokemon-carbon-jeu/releases/latest/download"
  local NOM="Pokemon Carbon"
  local DATE; DATE="$(date '+%Y-%m-%d %Hh%M')"

  dire() { printf '%s\n' "$*"; }
  stop() { dire ""; dire "Probleme : $*"; dire "Rien n'a ete efface : ton ancien jeu et tes sauvegardes sont intacts."; [ -n "${TMP:-}" ] && rm -rf "$TMP"; exit 1; }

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

  # Deja a jour ? (petit fichier version.txt de la derniere version ; absent = on installe quand meme)
  if [ -n "$ANCIEN" ] && [ -z "${CARBON_ZIP_LOCAL:-}" ]; then
    local v_loc v_net
    v_loc=$(sed -n 's/.*"gameVersion": *\([0-9]*\).*/\1/p' "$ANCIEN/Data/configs/infos_config.json" 2>/dev/null)
    v_net=$(curl -fsSL "$DEPOT/version.txt" 2>/dev/null | tr -dc '0-9')
    if [ -n "$v_loc" ] && [ "$v_loc" = "$v_net" ]; then
      dire "Ton jeu est deja a jour (version $v_loc). Je le lance."
      [ "${CARBON_NE_PAS_LANCER:-}" = 1 ] || open "$ANCIEN/Jouer.command"
      exit 0
    fi
  fi

  # Place libre : le zip + le jeu decompresse (environ 4 Go en tout, plus une marge)
  local libre; libre=$(df -k "$PARENT" | awk 'NR==2 {print $4}')
  [ "${libre:-0}" -gt "${CARBON_PLACE_MIN_KO:-6000000}" ] || stop "il faut au moins 6 Go de libre sur le Mac."

  # 2. Telechargement et decompression a cote, dans un dossier cache (meme disque : remplacement instantane)
  TMP="$(mktemp -d "$PARENT/.pokemon-carbon-installation.XXXXXX")" || stop "impossible de creer un dossier temporaire."
  if [ -n "${CARBON_ZIP_LOCAL:-}" ]; then
    cp "$CARBON_ZIP_LOCAL" "$TMP/jeu.zip" || stop "zip local introuvable."
  else
    dire "Telechargement du jeu (plus d'1 Go, quelques minutes)..."
    curl -fL --progress-bar -o "$TMP/jeu.zip" "$DEPOT/PokemonCarbon.zip" || stop "le telechargement a echoue (connexion Internet ?). Recolle la commande pour reessayer."
  fi
  dire "Decompression..."
  ditto -x -k "$TMP/jeu.zip" "$TMP/x" 2>/dev/null || stop "le fichier telecharge est abime. Recolle la commande pour reessayer."
  rm -f "$TMP/jeu.zip"
  local NEUF="$TMP/x/$NOM"
  [ -f "$NEUF/Jouer.command" ] && [ -d "$NEUF/moteur" ] || stop "le fichier telecharge n'est pas le bon."
  xattr -cr "$NEUF" 2>/dev/null; chmod -R u+w "$NEUF" 2>/dev/null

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

  local V; V=$(sed -n 's/.*"gameVersion": *\([0-9]*\).*/\1/p' "$DEST/Data/configs/infos_config.json" 2>/dev/null)
  dire ""
  dire "C'est installe (version ${V:-?}). Dossier du jeu : ${DEST/#$HOME/ton dossier de depart}"
  dire "Les fois suivantes : double-clic sur Jouer.command dans ce dossier, ou recolle la meme commande."
  if [ "${CARBON_NE_PAS_LANCER:-}" != 1 ]; then
    dire "Lancement du jeu..."
    open "$DEST/Jouer.command"
  fi
}

main "$@"
