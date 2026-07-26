# =============================================================================
#  Shellwood-Research :: default ZSH configuration
# =============================================================================
#  Ships in /etc/skel so every account created on this system inherits it.
# =============================================================================

# ------------------------------------------------------------- environment --
export EDITOR=nano
export VISUAL=nano
export PAGER=less
export LESS='-R -F -X'
export SHELLWOOD_VERSION=1.0

# ----------------------------------------------------------------- history --
HISTFILE=~/.zsh_history
HISTSIZE=50000
SAVEHIST=50000
setopt APPEND_HISTORY INC_APPEND_HISTORY SHARE_HISTORY
setopt HIST_IGNORE_DUPS HIST_IGNORE_ALL_DUPS HIST_IGNORE_SPACE
setopt HIST_REDUCE_BLANKS HIST_VERIFY EXTENDED_HISTORY

# ------------------------------------------------------------------ shell ---
setopt AUTO_CD AUTO_PUSHD PUSHD_IGNORE_DUPS
setopt INTERACTIVE_COMMENTS
setopt NO_BEEP
setopt PROMPT_SUBST

# ------------------------------------------------------------- completion ---
autoload -Uz compinit
# Regenerate the completion dump at most once a day
if [[ -n ~/.zcompdump(#qN.mh+24) ]]; then compinit; else compinit -C; fi
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}' 'r:|=*' 'l:|=* r:|=*'
zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
zstyle ':completion:*' group-name ''
zstyle ':completion:*:descriptions' format '%F{blue}-- %d --%f'
zmodload zsh/complist

# --------------------------------------------------------------- keybinds ---
bindkey -e                                        # emacs-style line editing
bindkey '^[[H'   beginning-of-line
bindkey '^[[F'   end-of-line
bindkey '^[[3~'  delete-char
bindkey '^[[1;5C' forward-word
bindkey '^[[1;5D' backward-word
autoload -U up-line-or-beginning-search down-line-or-beginning-search
zle -N up-line-or-beginning-search
zle -N down-line-or-beginning-search
bindkey '^[[A' up-line-or-beginning-search        # history search on Up
bindkey '^[[B' down-line-or-beginning-search

# =============================================================================
#  CROSS-OS ALIASES
# =============================================================================
#  Muscle memory from Windows and macOS keeps working on Shellwood-Research.
#  These are the headline mappings required by the platform specification.
# =============================================================================

# ---- Windows: directory listing -------------------------------------------
alias dir='ls'
alias dir/w='ls -C'
alias dir/p='ls | less'
alias dir/s='ls -R'
alias dir/a='ls -la'

# ---- Windows: networking ---------------------------------------------------
alias ipconfig='ip addr show'
alias 'ipconfig/all'='ip -details addr show'
alias 'ipconfig/release'='sudo dhclient -r'
alias 'ipconfig/renew'='sudo dhclient'
alias 'ipconfig/flushdns'='sudo resolvectl flush-caches'
alias ifconfig='ip addr show'
alias tracert='traceroute'
alias nslookup='dig'
alias netstat='ss -tunlp'
alias route='ip route'
alias getmac='ip link show'

# ---- Windows: filesystem ---------------------------------------------------
alias cls='clear'
alias copy='cp -i'
alias move='mv -i'
alias ren='mv -i'
alias del='rm -i'
alias erase='rm -i'
alias md='mkdir -p'
alias rd='rmdir'
alias type='cat'
alias more='less'
alias where='which -a'
alias attrib='ls -la'
alias tree='tree -C'
alias fc='find . -name'
alias xcopy='cp -r'

# ---- Windows: system -------------------------------------------------------
alias tasklist='ps aux'
alias taskkill='kill'
alias systeminfo='inxi -Fxz 2>/dev/null || (uname -a && lsb_release -a 2>/dev/null && free -h)'
alias chkdsk='sudo fsck'
alias sfc='sudo apt --fix-broken install'
alias shutdown='systemctl poweroff'
alias 'shutdown/r'='systemctl reboot'
alias ver='cat /etc/os-release'
alias set='env'
alias pause='read -k1 -s "?Press any key to continue..."'
alias explorer='thunar'
alias notepad='mousepad'
alias calc='galculator'
alias regedit='echo "Shellwood-Research has no registry. For Wine: use  wine regedit"'
alias control='xfce4-settings-manager'
alias cmd='bash'
alias powershell='zsh'

# ---- macOS -----------------------------------------------------------------
alias open='xdg-open'
alias pbcopy='xclip -selection clipboard'
alias pbpaste='xclip -selection clipboard -o'
alias say='spd-say'
alias finder='thunar .'
alias diskutil='lsblk'
alias softwareupdate='sudo apt update && sudo apt upgrade'
alias brew='echo "Shellwood-Research uses apt / flatpak. Try:  shellwood-store"'

# ---- Modern replacements (fall back silently when absent) ------------------
command -v eza     >/dev/null && { alias ls='eza --group-directories-first'
                                   alias ll='eza -l --git --group-directories-first'
                                   alias la='eza -la --git --group-directories-first'
                                   alias lt='eza --tree --level=2'; } \
                              || { alias ls='ls --color=auto --group-directories-first'
                                   alias ll='ls -lh'
                                   alias la='ls -lah'; }
command -v batcat  >/dev/null && alias bat='batcat'
command -v fdfind  >/dev/null && alias fd='fdfind'
alias grep='grep --color=auto'
alias egrep='egrep --color=auto'
alias fgrep='fgrep --color=auto'
alias df='df -h'
alias du='du -h'
alias free='free -h'
alias mkdir='mkdir -p'
alias ..='cd ..'
alias ...='cd ../..'
alias ....='cd ../../..'

# ---- Shellwood helpers -----------------------------------------------------
alias winerun='shellwood-exe'
alias store='shellwood-store'
alias snapshot='sudo timeshift --create --comments "manual"'
alias sysinfo='neofetch'
alias update='sudo apt update && sudo apt full-upgrade -y && flatpak update -y'

# =============================================================================
#  PROMPT
# =============================================================================
autoload -Uz vcs_info
zstyle ':vcs_info:git:*' formats ' %F{magenta}(%b)%f'
precmd() { vcs_info }
PROMPT='%F{cyan}%n%f@%F{blue}%m%f %F{yellow}%~%f${vcs_info_msg_0_}
%(?.%F{green}❯%f.%F{red}❯%f) '
RPROMPT='%F{8}%*%f'

# =============================================================================
#  PLUGINS  (packaged, not vendored)
# =============================================================================
[ -f /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh ] && \
  source /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh
ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=8'

[ -f /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ] && \
  source /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh

[ -f /usr/share/doc/fzf/examples/key-bindings.zsh ] && \
  source /usr/share/doc/fzf/examples/key-bindings.zsh
[ -f /usr/share/doc/fzf/examples/completion.zsh ] && \
  source /usr/share/doc/fzf/examples/completion.zsh

# =============================================================================
#  Windows-executable convenience
# =============================================================================
#  Typing  ./setup.exe  or  setup.exe  just works, because binfmt_misc hands
#  PE binaries to Wine. This function additionally lets  `run setup.exe`  work
#  from any directory.
run() { shellwood-exe "$@"; }

# Per-user overrides
[ -f ~/.zshrc.local ] && source ~/.zshrc.local
