# Shellwood-Research :: login shell profile
# Loaded for login shells; keeps PATH additions in one place.
typeset -U path
path=("$HOME/.local/bin" "$HOME/bin" /usr/local/bin $path)
export PATH

# Make the GTK global-menu modules available to every graphical session
# started from a login shell.
export GTK_MODULES="${GTK_MODULES:+$GTK_MODULES:}appmenu-gtk-module"
export UBUNTU_MENUPROXY=1

[ -f ~/.zshrc ] && source ~/.zshrc
