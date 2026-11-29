alias work='cd /c/workspace/'
alias g=git
alias gpull='git pull'
alias gpush='git push'
alias gpushn='git push --set-upstream origin $(git rev-parse --abbrev-ref HEAD)'
alias gc='git checkout'
alias gco='git checkout'
alias ga='git add .'
alias gcm='git commit -m'
alias gcmsg='git commit -m'
alias prod='npm run prod'
alias gro='git reset --hard @{u}'
alias pull-all='/c/workspace/scripts/bash/pull-all-repos.sh'
alias status-all='/c/workspace/scripts/bash/status-all-repos.sh'
alias push-all='/c/workspace/scripts/bash/push-all-repos.sh'
alias later='pwsh -NoProfile -File /c/workspace/ai-config/prompt-queue/queue-prompt.ps1'
alias ccontinue='pwsh -NoProfile -File /c/workspace/ai-config/prompt-queue/queue-prompt.ps1'

export NODE_OPTIONS=--openssl-legacy-provider

# Load Angular CLI autocompletion, when the CLI is installed.
command -v ng >/dev/null 2>&1 && source <(ng completion script)

# Wipe screen + scrollback after claude exits (exit or 2x ctrl+c). Mirrors PowerShell claude.
claude() { command claude "$@"; printf '\033[H\033[2J\033[3J'; }
