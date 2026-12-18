#!/usr/bin/env bash
# Part 2 of restore, run as the Linux user "machenike": Claude Code, the Claude system, every product, keys, heavy files.
# Safe to run again: finished steps are remembered in ~/.restore-state and skipped.
# Test knobs: RESTORE_SKIP_KEYS=1 RESTORE_SKIP_HEAVY=1 RESTORE_TARGET_PROFILE=/some/dir RESTORE_YES=1
set -euo pipefail
ST=$HOME/.restore-state; mkdir -p "$ST"
step() { [ -f "$ST/$1.done" ] && { echo "== $2: уже сделано"; return 1; }; echo "== $2"; }
done_() { touch "$ST/$1.done"; }
say() { printf '\n>>> %s\n' "$*"; }

[ "$(id -un)" = machenike ] || { echo "Запусти от пользователя machenike"; exit 1; }

if step tools "Claude Code и Node"; then
  command -v claude >/dev/null || curl -fsSL https://claude.ai/install.sh | bash
  if [ ! -d "$HOME/.nvm" ]; then
    curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash
  fi
  # shellcheck disable=SC1091
  . "$HOME/.nvm/nvm.sh" && nvm install --lts >/dev/null
  curl -LsSf https://astral.sh/uv/install.sh | sh >/dev/null
  done_ tools
fi

if step gh "Вход в GitHub"; then
  gh auth status >/dev/null 2>&1 || { say "Сейчас откроется вход в GitHub: скопируй код и подтверди в браузере."; gh auth login --web -h github.com -p https; }
  gh auth setup-git
  done_ gh
fi
OWNER=$(gh api user -q .login)
REPO=$HOME/claude-backup-repo

if step clone "Скачиваю систему Claude"; then
  [ -d "$REPO/.git" ] || gh repo clone "$OWNER/claude-backup" "$REPO" -- -q
  done_ clone
fi

# keys: main key with the password, or the paper recovery key
export GNUPGHOME=$HOME/.restore-gnupg; mkdir -p -m 700 "$GNUPGHOME"
PASS=""
if [ "${RESTORE_SKIP_KEYS:-0}" != 1 ]; then
  if [ -z "$(gpg --list-secret-keys 2>/dev/null)" ]; then
    read -rp "Помнишь пароль резервной копии? (д/н) " a
    if [ "$a" = н ] || [ "$a" = n ]; then
      say "Отсканируй QR с бумажного листа телефоном, вставь сюда весь текст ключа (с BEGIN по END) и нажми Enter:"
      K=""; while IFS= read -r l; do K+="$l"$'\n'; [[ $l == *"END PGP PRIVATE KEY BLOCK"* ]] && break; done
      printf '%s' "$K" | gpg --batch -q --import
    else
      read -rsp "Пароль: " PASS; echo
      printf '%s' "$PASS" | gpg --batch -q --pinentry-mode loopback --passphrase-fd 0 --import "$REPO/secrets/backup-private.asc"
    fi
  fi
fi
dec() { printf '%s' "$PASS" | gpg --batch -q --pinentry-mode loopback --passphrase-fd 0 -d "$@"; }

if step system "Система Claude: память, скиллы, настройки"; then
  RESTORE_YES=1 RESTORE_NO_SECRETS=1 bash "$REPO/home/tools/claude-backup/restore.sh" "$REPO"
  if [ "${RESTORE_SKIP_KEYS:-0}" != 1 ]; then
    dec "$REPO/secrets/secrets-latest.tar.gz.gpg" | tar -C "$HOME" -xzf -
    rm -f "$HOME/.claude/.credentials.json"
  fi
  done_ system
fi

if [ -n "${RESTORE_TARGET_PROFILE:-}" ]; then
  PROFILE=$RESTORE_TARGET_PROFILE
else
  PROFILE=$(wslpath "$(cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\r')")
fi
mkdir -p "$PROFILE"
map() { case "$1" in /mnt/c/Users/Machenike*) echo "$PROFILE${1#/mnt/c/Users/Machenike}";; *) echo "$1";; esac; }

if step products "Продукты"; then
  M=$HOME/tools/claude-backup/products.json
  n=0; total=$(jq '.products|length' "$M")
  while IFS=$'\t' read -r slug kind src; do
    dst=$(map "$src")
    if [ "$kind" = git ]; then
      [ -d "$dst/.git" ] || { mkdir -p "$(dirname "$dst")"; git clone -q "https://github.com/$OWNER/p-$slug.git" "$dst"; }
      git -C "$dst" ls-remote --exit-code origin refs/heads/backup/auto >/dev/null 2>&1 \
        && echo "     есть незакоммиченная работа: ветка backup/auto"
    else
      v=$HOME/vault/$slug
      [ -d "$v/.git" ] || git clone -q "https://github.com/$OWNER/p-$slug.git" "$v"
      mkdir -p "$dst"; rsync -rlt --exclude=/.git/ "$v/" "$dst/"
    fi
    n=$((n+1)); echo "  $n/$total $slug -> $dst"
  done < <(jq -r '.products[]|[.slug,.kind,.src]|@tsv' "$M")
  done_ products
fi

if [ "${RESTORE_SKIP_HEAVY:-0}" != 1 ] && step heavy "Тяжёлые файлы, ключи, базы"; then
  T=$HOME/.restore-heavy; rm -rf "$T"; mkdir -p "$T/parts" "$T/x"
  tag=$(gh release list --repo "$OWNER/heavy-vault" --exclude-drafts --limit 1 --json tagName -q '.[0].tagName')
  gh release download "$tag" --repo "$OWNER/heavy-vault" -D "$T/parts"
  cat "$T"/parts/heavy.tar.gpg.* | dec | tar -C "$T/x" -xf -
  [ -d "$T/x/mnt/c/Users/Machenike" ] && rsync -rlt "$T/x/mnt/c/Users/Machenike/" "$PROFILE/"
  [ -d "$T/x/home/machenike/.cache/heavy-tmp/db" ] && { mkdir -p "$HOME/server-db"; mv "$T/x/home/machenike/.cache/heavy-tmp/db/"* "$HOME/server-db/"; rm -rf "$T/x/home/machenike/.cache"; }
  [ -d "$T/x/home/machenike" ] && rsync -rlt "$T/x/home/machenike/" "$HOME/"
  rm -rf "$T"
  done_ heavy
fi

if step task "Ежедневная копия на этом компьютере"; then
  if command -v powershell.exe >/dev/null; then bash "$HOME/tools/claude-backup/install-task.sh"; fi
  done_ task
fi
rm -rf "$GNUPGHOME"
say "Готово. Осталось руками: список в $HOME/tools/claude-backup/RESTORE.md, раздел «Что сделать руками». Первым делом: claude, затем /login."
