# Shellwood-Research: export application menubars over DBus so the panel's
# global-menu plugin can display them.
if [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; then
    case ":${GTK_MODULES:-}:" in
        *:appmenu-gtk-module:*) ;;
        *) GTK_MODULES="${GTK_MODULES:+$GTK_MODULES:}appmenu-gtk-module" ;;
    esac
    export GTK_MODULES
    export UBUNTU_MENUPROXY=1
    # Qt applications use the DBus menu exporter directly
    export QT_QPA_PLATFORMTHEME="${QT_QPA_PLATFORMTHEME:-gtk2}"
fi
