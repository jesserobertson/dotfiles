function wallpaper --description 'Set the sway wallpaper and re-theme everything from it with wallust'
    argparse h/help r/random -- $argv
    or return 1

    set -l dir ~/Pictures/wallpapers
    set -l link ~/.config/sway/wallpaper

    if set -q _flag_help
        echo "Usage: wallpaper IMAGE      set IMAGE as wallpaper and theme"
        echo "       wallpaper -r         pick a random image from $dir"
        echo "       wallpaper            show the current wallpaper"
        echo
        echo "Images from elsewhere are copied into $dir first."
        return 0
    end

    if not command -q swaymsg; or not command -q wallust
        echo "wallpaper: needs sway and wallust (Linux desktop only)" >&2
        return 1
    end

    # Pick the image
    set -l img
    if set -q _flag_random
        set img (find $dir -maxdepth 1 -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) | shuf -n1)
        if test -z "$img"
            echo "wallpaper: no images in $dir" >&2
            return 1
        end
    else if test (count $argv) -eq 0
        if test -L $link
            readlink -f $link
        else
            echo "wallpaper: none set yet (try: wallpaper IMAGE)" >&2
        end
        return 0
    else
        set img (realpath -- $argv[1] 2>/dev/null)
        if not test -f "$img"
            echo "wallpaper: no such file: $argv[1]" >&2
            return 1
        end
    end

    # Keep wallpapers in one place so the link survives Downloads clean-ups
    mkdir -p $dir
    set -l real_dir (realpath $dir)
    if test (dirname $img) != $real_dir
        cp -n -- $img $real_dir/
        set img $real_dir/(basename $img)
    end

    # Sway's config uses `output * bg ~/.config/sway/wallpaper fill`, so the
    # link makes the choice stick across reboots
    ln -sfn -- $img $link

    echo "Theming from "(basename $img)"..."
    # Pass 1: ANSI-ordered palette tinted by the image -> terminal + editor syntax
    wallust run -C ~/.config/wallust/wallust-ansi.toml -- $img
    or return 1
    # Pass 2: the image's own colours -> sway, waybar, tmux, editor accents/background.
    # -s: don't re-send terminal colour sequences, so terminals keep pass 1's palette
    wallust run -s -- $img
    or return 1

    # Login screen: SDDM can't read your home folder, so the image puts a
    # wheel-writable drop spot in /var/lib/sddm-wallpaper. Downscale so the
    # greeter isn't decoding an 11k-pixel image at every boot.
    set -l login_bg /var/lib/sddm-wallpaper/current.jpg
    if test -w (dirname $login_bg)
        if command -q ffmpeg
            ffmpeg -loglevel error -y -i $img -vf "scale='min(3840,iw)':-2" -q:v 3 $login_bg
        else
            cp -- $img $login_bg
        end
        and chmod 644 $login_bg
    end

    # Reload everything that can reload itself
    swaymsg reload >/dev/null                               # sway colours + wallpaper
    pkill -USR2 -x waybar                                   # waybar stylesheet
    pkill -USR1 -x hx                                       # helix config + theme
    if command -q tmux; and tmux has-session 2>/dev/null
        tmux source-file ~/.config/tmux/tmux.conf
    end
    # alacritty watches its config imports, so it updates by itself

    echo "Done. Restart nvim to pick up its new palette."
end
