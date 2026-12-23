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

# keys: main key with the password, or the paper recovery key.
# Asked on every run (the keyring is temporary) and checked at once by a trial decryption.
export GNUPGHOME=""
PASS=""
# the passphrase goes through fd 3: stdin carries the encrypted data
dec() { gpg --batch -q --pinentry-mode loopback --passphrase-fd 3 -d "$@" 3< <(printf '%s' "$PASS"); }
drop_keyring() { [ -n "$GNUPGHOME" ] || return 0; gpgconf --kill gpg-agent 2>/dev/null || true; rm -rf "$GNUPGHOME"; }
fresh_keyring() { drop_keyring; GNUPGHOME=$(mktemp -d "$HOME/.rk$1.XXXXXX"); }
trap drop_keyring EXIT
# $1 = key text. Trial decryption right away, because import alone accepts a wrong password.
# gpg 2.4.8 says "Bad passphrase" to a CORRECT password for some lengths of the GNUPGHOME path; a repeat or a folder
# name of another length helps, and a folder that worked once keeps working. So: 10 lengths, 3 tries each.
KEYTEXT=""
load_key() {
  local pad="" i n
  KEYTEXT=$1
  for n in 1 2 3 4 5 6 7 8 9 10; do
    fresh_keyring "$pad"; pad+="-try$n"
    gpg --batch -q --pinentry-mode loopback --passphrase-fd 3 --import 3< <(printf '%s' "$PASS") <<<"$KEYTEXT" 2>/dev/null || continue
    for i in 1 2 3; do dec "$REPO/secrets/secrets-latest.tar.gz.gpg" >/dev/null 2>&1 && return 0; done
  done
  return 1
}
ask_key() {
  local a k l
  read -rp "Помнишь пароль резервной копии? (д/н) " a || exit 1
  case "$a" in
    н|Н|n|N)
      say "Отсканируй QR с бумажного листа телефоном, вставь сюда весь текст ключа (с BEGIN по END) и нажми Enter:"
      PASS=""; k=""; while IFS= read -r l; do k+="$l"$'\n'; [[ $l == *"END PGP PRIVATE KEY BLOCK"* ]] && break; done
      load_key "$k";;
    *)
      read -rsp "Пароль (буквы на экране не видны): " PASS || exit 1; echo; echo "Проверяю, это до минуты..."
      load_key "$(cat "$REPO/secrets/backup-private.asc")";;
  esac
}
if [ "${RESTORE_SKIP_KEYS:-0}" != 1 ] && { [ ! -f "$ST/system.done" ] || [ ! -f "$ST/heavy.done" ]; }; then
  until ask_key; do say "Не подошло. Попробуй ещё раз."; done
  say "Ключ подошёл."
fi

if [ -n "${RESTORE_TARGET_PROFILE:-}" ]; then
  PROFILE=$RESTORE_TARGET_PROFILE
else
  PROFILE=$(wslpath "$(cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\r')")
fi
mkdir -p "$PROFILE"
map() { case "$1" in /mnt/c/Users/Machenike*) echo "$PROFILE${1#/mnt/c/Users/Machenike}";; *) echo "$1";; esac; }

if step system "Система Claude: память, скиллы, настройки"; then
  # RESTORE_PROFILE: restore.sh must write the Windows .claude to the same profile as the products (and never past the test profile)
  RESTORE_YES=1 RESTORE_NO_SECRETS=1 RESTORE_PROFILE="$PROFILE" bash "${RESTORE_SH:-$REPO/home/tools/claude-backup/restore.sh}" "$REPO"
  if [ "${RESTORE_SKIP_KEYS:-0}" != 1 ]; then
    dec "$REPO/secrets/secrets-latest.tar.gz.gpg" | tar -C "$HOME" -xzf - --exclude=.config/gh   # keep today's GitHub login, the old token may be revoked
    rm -f "$HOME/.claude/.credentials.json"
  fi
  done_ system
fi

# the restored .gitconfig points at the old computer's gh path: set it again, or no product can be cloned
gh auth setup-git


# one lost connection must not stop the other products: 4 tries, clone into a temporary folder, then rename
clone() {
  local url=$1 dst=$2 t try
  [ -d "$dst/.git" ] && return 0
  t="$dst.part"; mkdir -p "$(dirname "$dst")"
  for try in 1 2 3 4; do
    rm -rf "$t"
    if git clone -q "$url" "$t"; then
      if [ -d "$dst" ]; then rsync -rlt "$t/" "$dst/" && rm -rf "$t"; else mv "$t" "$dst"; fi
      return 0
    fi
    sleep $((try*10))
  done
  rm -rf "$t"; return 1
}
# git product: the branch that was open on the old computer (branches.tsv, written by push_products.py),
# plus the uncommitted work from backup/auto when it grew from the tip of that branch
open_branch() {
  local slug=$1 dst=$2 br
  br=$(awk -F'\t' -v s="$slug" '$1==s{print $2}' "$HOME/tools/claude-backup/branches.tsv" 2>/dev/null || true)
  if [ -n "$br" ] && [ "$br" != "$(git -C "$dst" branch --show-current)" ]; then
    git -C "$dst" checkout -q "$br" && echo "     открыта рабочая ветка $br"
  fi
  if git -C "$dst" rev-parse -q --verify origin/backup/auto >/dev/null; then
    if [ "$(git -C "$dst" rev-parse -q --verify 'origin/backup/auto^' || true)" = "$(git -C "$dst" rev-parse HEAD)" ]; then
      git -C "$dst" restore --source=origin/backup/auto --worktree -- . && echo "     незакоммиченная работа возвращена в папку"
    else
      echo "     есть старая незакоммиченная работа: ветка origin/backup/auto"
    fi
  fi
}
if step products "Продукты"; then
  M=$HOME/tools/claude-backup/products.json
  n=0; total=$(jq '.products|length' "$M"); failed=()
  while IFS=$'\t' read -r slug kind src; do
    dst=$(map "$src"); n=$((n+1)); url="https://github.com/$OWNER/p-$slug.git"
    if [ "$kind" = git ]; then
      if [ ! -d "$dst/.git" ]; then clone "$url" "$dst" && open_branch "$slug" "$dst" || { failed+=("$slug"); echo "  $n/$total $slug НЕ СКАЧАН"; continue; }; fi
    else
      v=$HOME/vault/$slug
      clone "$url" "$v" || { failed+=("$slug"); echo "  $n/$total $slug НЕ СКАЧАН"; continue; }
      mkdir -p "$dst"; rsync -rlt --exclude=/.git/ "$v/" "$dst/"
    fi
    echo "  $n/$total $slug -> $dst"
  done < <(jq -r '.products[]|[.slug,.kind,.src]|@tsv' "$M")
  if [ ${#failed[@]} -eq 0 ]; then done_ products
  else say "Не скачались: ${failed[*]}. Остальное продолжаю. Запусти команду ещё раз, она докачает только их."; fi
fi

if [ "${RESTORE_SKIP_HEAVY:-0}" != 1 ] && step heavy "Тяжёлые файлы, ключи, базы"; then
  T=$HOME/.restore-heavy; rm -rf "$T/x"; mkdir -p "$T/parts" "$T/x"
  tag=$(gh release list --repo "$OWNER/heavy-vault" --exclude-drafts --limit 1 --json tagName -q '.[0].tagName')
  # 5 GB: a part that is already here in full is not downloaded again after a lost connection
  get_parts() {
    local name size bad=0
    while IFS=$'\t' read -r name size; do
      [ "$(stat -c %s "$T/parts/$name" 2>/dev/null || echo 0)" = "$size" ] && continue
      gh release download "$tag" --repo "$OWNER/heavy-vault" -D "$T/parts" -p "$name" --clobber </dev/null || bad=1
    done < <(gh release view "$tag" --repo "$OWNER/heavy-vault" --json assets -q '.assets[]|[.name,.size]|@tsv')
    [ "$bad" = 0 ] && ls "$T"/parts/heavy.tar.gpg.* >/dev/null 2>&1
  }
  get_parts || get_parts || get_parts || { say "Архив скачался не весь. Запусти команду ещё раз, готовые части останутся."; exit 1; }
  ok=0
  for try in 1 2 3; do
    cat "$T"/parts/heavy.tar.gpg.* | dec | tar -C "$T/x" -xf - && { ok=1; break; }
    load_key "$KEYTEXT" || true
  done
  [ "$ok" = 1 ] || { say "Архив тяжёлых файлов не открылся. Запусти команду ещё раз."; exit 1; }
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
say "Готово. Осталось руками: список в $HOME/tools/claude-backup/RESTORE.md, раздел «Что сделать руками». Первым делом: claude, затем /login."
