alias alx='alsamixer'
alias zel='zellij'
alias neo='~/.local/bin/lvim'
alias dcu='docker context use'
# alias dpsa='docker ps --all'


# General Navigation
alias ..="cd .."
alias ...="cd ../.."
alias ....="cd ../../.."
alias ls="ls --color=auto"
alias ll="ls -lah"       # Detailed list, human-readable
alias l="ls -CF"

# Safety First
alias rm="rm -i"         # Prompt before deleting
alias cp="cp -i"         # Prompt before overwriting
alias mv="mv -i"         # Prompt before overwriting
alias mkdir="mkdir -pv"  # Create parent directories and be verbose

# Docker Shortcuts
alias d="docker"
alias dc="docker-compose"
alias dps="docker ps --format 'table {{.ID}}\t{{.Names}}\t{{.Status}}\t{{.Ports}}'"
alias dimg="docker images"
alias dtail="docker logs -f"
alias dstats="docker stats --format \"table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.NetIO}}\""

# Cleanup: Remove all stopped containers and dangling images
alias dclean="docker system prune -f"
alias dstopall='docker stop $(docker ps -q)'

alias g="git"
alias gs="git status"
alias ga="git add"
alias gaa="git add --all"
alias gc="git commit -m"
alias gp="git push"
alias gpl="git pull"
alias glog="git log --oneline --graph --decorate"
alias gb="git branch"
alias gco="git checkout"
alias gd="git diff"

# Moonlight microphone (netmic): status of this machine and every host
alias mic="netmic"

# Check open ports
alias ports="netstat -tulanp"

# External IP check
alias myip="curl -s https://ifconfig.me && echo"

# Process monitoring (requires 'htop' or 'btop')
alias top="htop"

# Reload shell config quickly
alias reload="source ~/.bashrc"

# Copy path to clipboard (requires xclip)
alias cppath='pwd | xclip -selection clipboard'

# Search command history
alias hgrep='history | grep'

# Generate a random 32-character password
alias genpass="openssl rand -base64 24"

# Quick Python HTTP Server for file sharing
alias pyserve="python3 -m http.server 8080"

alias real="sudo vim ~/.bash_aliases"
alias ral="cat ~/.bash_aliases"

alias cb='xclip -selection clipboard'
