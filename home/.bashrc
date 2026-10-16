# ~/.bashrc — arch-laptop bundle. Trimmed port of the desktop's bashrc:
# every external loader is guarded so a fresh install starts without errors.
[[ $- != *i* ]] && return

HISTCONTROL=ignoreboth
HISTSIZE=10000
HISTFILESIZE=20000
shopt -s histappend checkwinsize

alias ls='ls --color=auto'
alias grep='grep --color=auto'
alias ll='ls -alF'
alias la='ls -A'
alias l='ls -CF'
alias alert='notify-send --urgency=low -i "$([ $? = 0 ] && echo terminal || echo error)" "$(history|tail -n1|sed -e '\''s/^\s*[0-9]\+\s*//;s/[;&|]\s*alert$//'\'')"'

[ -f ~/.bash_aliases ] && . ~/.bash_aliases
[ -f /usr/share/bash-completion/bash_completion ] && . /usr/share/bash-completion/bash_completion

# PATH
export PATH="$HOME/.local/bin:$PATH"
export PNPM_HOME="$HOME/.local/share/pnpm"
case ":$PATH:" in *":$PNPM_HOME:"*) ;; *) export PATH="$PNPM_HOME:$PATH" ;; esac
export BUN_INSTALL="$HOME/.bun"
[ -d "$BUN_INSTALL/bin" ] && export PATH="$BUN_INSTALL/bin:$PATH"
[ -d "$HOME/go/bin" ] && export PATH="$PATH:$HOME/go/bin"
[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"

# nvm (optional — install it and the .nvmrc auto-switch comes back)
export NVM_DIR="$HOME/.nvm"
if [ -s "$NVM_DIR/nvm.sh" ]; then
  . "$NVM_DIR/nvm.sh"
  [ -s "$NVM_DIR/bash_completion" ] && . "$NVM_DIR/bash_completion"
  autoload_nvmrc() {
    local node_version nvmrc_path nvmrc_node_version
    node_version="$(nvm version)"
    nvmrc_path="$(nvm_find_nvmrc)"
    if [ -n "$nvmrc_path" ]; then
      nvmrc_node_version=$(nvm version "$(cat "${nvmrc_path}")")
      if [ "$nvmrc_node_version" = "N/A" ]; then nvm install
      elif [ "$nvmrc_node_version" != "$node_version" ]; then nvm use; fi
    elif [ "$node_version" != "$(nvm version default)" ]; then
      nvm use default
    fi
  }
  cd() { builtin cd "$@" && autoload_nvmrc; }
  autoload_nvmrc
fi

# --- CLI upgrades (each loads only if installed) ---
# fzf: Ctrl+R fuzzy history, Ctrl+T file picker, Alt+C cd into dir
[ -f /usr/share/fzf/key-bindings.bash ] && . /usr/share/fzf/key-bindings.bash
[ -f /usr/share/fzf/completion.bash ] && . /usr/share/fzf/completion.bash
# zoxide: `z proj` jumps to the best match among dirs you've visited, `zi` picks interactively
command -v zoxide >/dev/null && eval "$(zoxide init bash)"
command -v mise >/dev/null && eval "$(mise activate bash)"      # per-project tool versions
command -v direnv >/dev/null && eval "$(direnv hook bash)"     # per-project .envrc
# eza: ls with icons and git status
if command -v eza >/dev/null; then
  alias ls='eza --group-directories-first'
  alias ll='eza -alF --git --group-directories-first --icons=auto'
  alias la='eza -a --group-directories-first'
  alias lt='eza --tree --level=2 --icons=auto'
fi
# Arch: read the news before upgrading, list packages with known CVEs
alias update='station update'   # news since last upgrade, paru -Syu, flatpak, reboot/.pacnew check
alias cves='arch-audit --upgradable'
# unknown command -> "it's in package X" (pkgfile database, refreshed daily by pkgfile-update.timer)
[ -f /usr/share/doc/pkgfile/command-not-found.bash ] && . /usr/share/doc/pkgfile/command-not-found.bash
# recoverable delete: `del file` moves to trash (`trash-list`, `trash-restore`)
command -v trash-put >/dev/null && alias del='trash-put'
# clipboard: `cmd | cpb` copies, `cpb` alone (nothing piped) prints the clipboard
cpb() { if [ -t 0 ]; then xclip -selection clipboard -o; else xclip -selection clipboard; fi; }
# tb [words]: fuzzy-search the toolbox cheat sheet (same content as Ctrl+Shift+Alt+L); Enter copies
tb() {
  local pick
  pick=$(toolbox-cheatsheet --dump | fzf --delimiter='\t' --with-nth=2,3 --tabstop=4 --query="$*" \
         --prompt='toolbox> ' --preview-window=hidden) || return
  pick=$(cut -f2 <<<"$pick"); printf '%s' "$pick" | xclip -selection clipboard; echo "copied: $pick"
}

export SSH_AUTH_SOCK="$XDG_RUNTIME_DIR/ssh-agent.socket"
export TERMINAL=xfce4-terminal

alias v="alsamixer"
alias cdanger='claude --dangerously-skip-permissions'

killp() {
  if [ -z "$1" ]; then echo "Usage: killp <port_number>"
  else sudo kill -9 $(sudo lsof -t -i:"$1"); fi
}
rmd() { pandoc "$1" | lynx -stdin; }

command -v starship >/dev/null && eval "$(starship init bash)"

# Machine/person-specific aliases and env (not in the repo)
[ -f ~/.bashrc.local ] && . ~/.bashrc.local
