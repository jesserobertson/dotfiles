# Source me:   . /home/linuxbrew/devtools/init.sh      (POSIX sh; bash/zsh/dash)
#
# Activates the dev-tools layer in the current shell: puts Homebrew's tools on
# PATH and, once per $HOME, applies the dotfiles snapshot shipped in the layer
# (copied to ~/.local/share/chezmoi first; no network, no run_ scripts). Works whether the layer is mounted read-only or
# baked in.
#   DEVTOOLS_NO_DOTFILES=1   skip applying the dotfiles
_dt=/home/linuxbrew
export HOMEBREW_PREFIX="$_dt/.linuxbrew"
export HOMEBREW_CELLAR="$HOMEBREW_PREFIX/Cellar"
export HOMEBREW_REPOSITORY="$HOMEBREW_PREFIX/Homebrew"
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_ENV_HINTS=1
case ":$PATH:" in
    *":$HOMEBREW_PREFIX/bin:"*) ;;
    *) export PATH="$HOMEBREW_PREFIX/bin:$HOMEBREW_PREFIX/sbin:$PATH" ;;
esac

_marker="${HOME:-/root}/.local/state/devtools-dotfiles-applied"
if [ -z "${DEVTOOLS_NO_DOTFILES:-}" ] && [ ! -e "$_marker" ] && command -v chezmoi >/dev/null 2>&1; then
    # chezmoi wants a writable source dir (it writes a .git), and the layer may be
    # mounted read-only, so work from a copy at the usual location.
    _src="${XDG_DATA_HOME:-${HOME:-/root}/.local/share}/chezmoi"
    if [ ! -e "$_src" ]; then
        mkdir -p "$(dirname "$_src")" && cp -a "$_dt/devtools/dotfiles" "$_src"
    fi
    if chezmoi init --apply --exclude=scripts --no-tty >/dev/null 2>&1; then
        mkdir -p "$(dirname "$_marker")" && : > "$_marker"
    else
        echo "devtools: applying the dotfiles failed (try: chezmoi init --apply --exclude=scripts)" >&2
    fi
fi
unset _dt _marker _src
