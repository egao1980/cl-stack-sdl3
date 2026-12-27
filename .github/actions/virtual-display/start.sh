#!/usr/bin/env bash
# See action.yml. Env: SERVER (x11 or wayland), PACKAGES, RUNNER_KIND.
set -euo pipefail

[[ "$RUNNER_KIND" == github-hosted ]] || { echo "::error::hosted runners only: this installs packages"; exit 1; }

common=(libgl1-mesa-dri libegl1 libegl-mesa0 libgles2 libgbm1 mesa-utils mesa-utils-extra
  dbus libxkbcommon0 fontconfig fonts-dejavu-core fonts-noto-core fonts-noto-cjk)
case "$SERVER" in
  x11) wanted=(xvfb openbox x11-utils libx11-6 libxext6 libxrandr2 libxcursor1 libxfixes3 libxi6 libxss1 libxtst6 libxkbcommon-x11-0) ;;
  wayland) wanted=(weston libwayland-client0 libwayland-egl1 libwayland-cursor0 libdecor-0-0) ;;
  *) echo "::error::server is x11 or wayland, not '$SERVER'"; exit 1 ;;
esac
sudo apt-get update -qq
# shellcheck disable=SC2086
sudo apt-get install -y -qq --no-install-recommends "${common[@]}" "${wanted[@]}" $PACKAGES > /tmp/virtual-display-apt.log 2>&1 \
  || { tail -40 /tmp/virtual-display-apt.log; exit 1; }

runtime="$RUNNER_TEMP/xdg-runtime"
mkdir -p "$runtime"
chmod 700 "$runtime"
export XDG_RUNTIME_DIR="$runtime"
# Mesa's CPU driver: say so beside every number and picture made here.
export LIBGL_ALWAYS_SOFTWARE=1
give() { printf '%s=%s\n' "$1" "$2" >> "$GITHUB_ENV"; }

wait_for() { # what, command...
  local what="$1"; shift
  for _ in $(seq 1 100); do "$@" >/dev/null 2>&1 && return 0; sleep 0.1; done
  echo "::error::$what did not start"; tail -40 /tmp/virtual-display-*.log; exit 1
}

bus="unix:path=$runtime/bus"
setsid dbus-daemon --session --address="$bus" --nofork > /tmp/virtual-display-dbus.log 2>&1 < /dev/null &
wait_for "the D-Bus session" test -S "$runtime/bus"
export DBUS_SESSION_BUS_ADDRESS="$bus"

if [[ "$SERVER" == x11 ]]; then
  setsid Xvfb :99 -screen 0 1600x1200x24 -nolisten tcp > /tmp/virtual-display-xvfb.log 2>&1 < /dev/null &
  export DISPLAY=:99
  wait_for "Xvfb" xdpyinfo
  # Focus, minimising and restoring are a window manager's work.
  setsid openbox > /tmp/virtual-display-openbox.log 2>&1 < /dev/null &
  wait_for "openbox" sh -c 'xprop -root _NET_SUPPORTING_WM_CHECK | grep -q "window id"'
  give DISPLAY :99
  give SDL_VIDEO_DRIVER x11
else
  setsid weston --backend=headless --width=1600 --height=1200 --socket=wayland-9 --idle-time=0 \
    > /tmp/virtual-display-weston.log 2>&1 < /dev/null &
  wait_for "weston" test -S "$runtime/wayland-9"
  export WAYLAND_DISPLAY=wayland-9
  give WAYLAND_DISPLAY wayland-9
  give SDL_VIDEO_DRIVER wayland
fi
give XDG_RUNTIME_DIR "$runtime"
give DBUS_SESSION_BUS_ADDRESS "$bus"
give LIBGL_ALWAYS_SOFTWARE 1
echo "display: $SERVER, $(. /etc/os-release && echo "$PRETTY_NAME"), $(uname -m)"
eglinfo -B 2>/dev/null | grep -iE 'platform|vendor|renderer|version' | sort -u | head -20 || true
