#!/bin/sh
# MPV Translate Subtitles — installer
#
# Usage:
#   ./install.sh                    # install latest tagged release
#   ./install.sh --ref v0.6         # install a specific tag
#   ./install.sh --only-conf        # print the generated conf to stdout
#   curl -fsSL <raw-url>/install.sh | sh
#   MPV_TRANSLATE_SUBTITLES_REF=v0.6 sh -c 'curl -fsSL <raw-url>/install.sh | sh'
#
# Options:
#   --ref <tag>        tag to install (default: latest tag; minimum: v0.6)
#   --only-conf        only generate the config file and print it to stdout;
#                      do not install anything
#
# Environment:
#   MPV_TRANSLATE_SUBTITLES_REF     same as --ref
#   MPV_TRANSLATE_SUBTITLES_CONFIG  config dir (default: ~/.config/mpv)
#   MPV_TRANSLATE_NONINTERACTIVE=1  skip prompts (write defaults)
#   MPV_TRANSLATE_SKIP_MENU=1       skip the in-player menu step
#
# Interactive installs prompt for the settings in the conf. An existing
# conf is never blindly overwritten: each detected setting asks whether to
# keep the current value, use the installer default, or set a new one (and
# custom keys not in the defaults file are left untouched).
#
# Non-destructive: only writes to the config dir, never system dirs.
# A menu.conf backup is kept at menu.conf.bak.

set -eu

REPO="kikoninja/mpv-translate-subtitles"
MIN_SUPPORTED="v0.6"
DEFAULT_REF="v0.6"

# ---- arg parsing -----------------------------------------------------------
REF="${MPV_TRANSLATE_SUBTITLES_REF:-}"
ONLY_CONF=0
while [ $# -gt 0 ]; do
    case "$1" in
        --ref) REF="$2"; shift 2 ;;
        --ref=*) REF="${1#--ref=}"; shift ;;
        --only-conf) ONLY_CONF=1; shift ;;
        -h|--help) grep '^#' "$0" | sed 's/^# *//'; exit 0 ;;
        *) echo "unknown option: $1" >&2; exit 2 ;;
    esac
done

# ---- helpers ---------------------------------------------------------------
die() { echo "install: error: $*" >&2; exit 1; }
info() { echo "install: $*" >&2; }

semver_ge() {
    # $1 >= $2  for tags like v0.6 or v0.6.1
    a=$(echo "$1" | sed 's/^v//'); b=$(echo "$2" | sed 's/^v//')
    IFS=. read -r am am2 am3 <<SEMVAR
$a
SEMVAR
    IFS=. read -r bm bm2 bm3 <<SEMVAR
$b
SEMVAR
    am=${am:-0}; am2=${am2:-0}; am3=${am3:-0}
    bm=${bm:-0}; bm2=${bm2:-0}; bm3=${bm3:-0}
    [ "$am" -gt "$bm" ] && return 0
    [ "$am" -eq "$bm" ] && [ "$am2" -gt "$bm2" ] && return 0
    [ "$am" -eq "$bm" ] && [ "$am2" -eq "$bm2" ] && [ "$am3" -ge "$bm3" ] && return 0
    return 1
}

# ---- resolve source tree ---------------------------------------------------
SRC_DIR=""
LOCAL=0
if [ -f scripts/translate-subtitles/main.lua ]; then
    # local mode: run from a checkout
    LOCAL=1
    SRC_DIR="$PWD"
    info "local checkout: $SRC_DIR (the checked-out tree is used as-is)"
fi

# ---- resolve ref (download mode only) --------------------------------------
# In local checkout mode the ref is only used for informational messages and
# is not verified against the minimum-supported floor.
if [ "$LOCAL" -eq 0 ]; then
    if [ -z "$REF" ]; then
        if command -v curl >/dev/null 2>&1; then
            REF=$(curl -fsSL "https://api.github.com/repos/$REPO/tags?per_page=100" 2>/dev/null \
                | grep '"name"' | sed -E 's/.*"name": *"([^"]+)".*/\1/' \
                | sort -t. -k2 -n -k1 -n -k3 -n | tail -1) || REF=""
        fi
        REF="${REF:-$DEFAULT_REF}"
    fi

    # sort above is best-effort; enforce the floor explicitly
    semver_ge "$REF" "$MIN_SUPPORTED" || die "ref '$REF' is older than the minimum supported version ($MIN_SUPPORTED)"

    command -v curl >/dev/null 2>&1 || die "curl is required to download the release"
    command -v tar >/dev/null 2>&1 || die "tar is required to unpack the release"
    info "downloading $REF from $REPO"
    SRC_DIR=$(mktemp -d)
    curl -fsSL "https://github.com/$REPO/archive/refs/tags/$REF.tar.gz" -o "$SRC_DIR/pkg.tar.gz" \
        || die "failed to download tag $REF"
    tar -xzf "$SRC_DIR/pkg.tar.gz" -C "$SRC_DIR" --strip-components=1 \
        || die "failed to unpack tag $REF"
else
    # local checkout: keep the caller-provided ref (if any) for informational
    # messages; default to "local"
    REF="${REF:-local}"
fi

# ---- config generation -----------------------------------------------------
# The conf is generated from the canonical mpv-translate-default.conf that
# ships with the script (single source of truth for properties and defaults).
SRC_DEFAULTS="$SRC_DIR/scripts/translate-subtitles/mpv-translate-default.conf"
[ -f "$SRC_DEFAULTS" ] || die "defaults file missing: $SRC_DEFAULTS (is '$SRC_DIR' a complete checkout?)"

conf_escape() {
    # escape for use in a sed replacement string
    printf '%s' "$1" | sed -e 's/[&|\\]/\\&/g'
}

get_default() {
    # print the default value of a known key from the defaults file
    grep -E "^$1=" "$SRC_DEFAULTS" | head -1 | cut -d= -f2-
}

key_exists() {
    # is a key present in the defaults file? (regardless of its value)
    grep -qE "^$1=" "$SRC_DEFAULTS"
}

# only-conf: emit the conf on stdout and stop (used by CI to attach a
# generated conf to a release). Informational messages go to stderr so the
# generated output on stdout stays clean.
if [ "$ONLY_CONF" -eq 1 ]; then
    {
        echo "# translate-subtitles options (generated from mpv-translate-default.conf, $REF)"
        cat "$SRC_DEFAULTS"
    }
    exit 0
fi

# ---- config dir --------------------------------------------------------------
CONFIG_DIR="${MPV_TRANSLATE_SUBTITLES_CONFIG:-$HOME/.config/mpv}"
OPTS_DIR="$CONFIG_DIR/script-opts"
MENU_CONF="$CONFIG_DIR/menu.conf"
mkdir -p "$OPTS_DIR"

# ---- install scripts ------------------------------------------------------
INSTALLED_DIR="$CONFIG_DIR/scripts/translate-subtitles"
info "installing scripts to $INSTALLED_DIR"
mkdir -p "$INSTALLED_DIR"
cp -r "$SRC_DIR/scripts/translate-subtitles/." "$INSTALLED_DIR/"

CONF="$OPTS_DIR/translate-subtitles.conf"

# ---- interactive prompts / conf writing ------------------------------------
# The conf is a user-owned file: it is never blindly overwritten.
# - Non-interactive: write defaults only for a fresh conf; existing conf kept.
# - Interactive: prompt for every detected setting. For an existing conf each
#   detected setting offers 1) keep current (default) 2) use installer
#   default 3) set new value. For a fresh conf, Enter accepts the default.
# Values are collected on disk to avoid eval; changed lines are then updated
# in place with sed so unrelated comments/key order are preserved.

get_current() {
    grep -E "^$1=" "$CONF" 2>/dev/null | head -1 | cut -d= -f2-
}

VALUES=$(mktemp)
: > "$VALUES"

get_collected() { grep -E "^$1=" "$VALUES" | head -1 | cut -d= -f2-; }

set_collected() {
    # $1 ass: key, $2: value
    awk -v k="$1" 'index($0, k "=") != 1' "$VALUES" > "$VALUES.tmp" && cat "$VALUES.tmp" > "$VALUES" && rm "$VALUES.tmp"
    printf '%s=%s\n' "$1" "$2" >> "$VALUES"
}

INTERACTIVE=0
TTY=

if [ -z "${MPV_TRANSLATE_NONINTERACTIVE:-}" ] && [ -r /dev/tty ] 2>/dev/null; then
    INTERACTIVE=1
    TTY=/dev/tty
fi

if [ "$INTERACTIVE" -eq 1 ]; then
    {
        echo
        if [ -f "$CONF" ]; then
            echo "Existing config found: $CONF"
            echo "For each setting choose:"
            echo "  1) keep current value (default)"
            echo "  2) use installer default"
            echo "  3) set a new value"
        else
            echo "Install options (press Enter to accept the default):"
        fi
    } > "$TTY"

    if [ -f "$CONF" ]; then
        # prompt for the settings detected in the existing conf
        EXISTING_KEYS=$(awk 'NF && $1 !~ /^#/ { k = $1; sub(/=.*/, "", k); print k }' "$CONF" | sort -u)
        for k in $EXISTING_KEYS; do
            # only prompt about known options; leave unknown/custom keys alone
            key_exists "$k" || continue
            dflt=$(get_default "$k")
            cur=$(get_current "$k")
            # if the current value already equals the installer default,
            # there is nothing to choose — keep silently
            if [ "$cur" = "$dflt" ]; then
                set_collected "$k" "$cur"
                info "'$k' already matches the default; keeping it"
                continue
            fi
            {
                echo
                echo "$k: current='$cur'  default='$dflt'"
                printf 'Choice [1]: '
            } > "$TTY"
            read -r ans < "$TTY" || ans=""
            case "$ans" in
                1|"") new="$cur" ;;
                2) new="$dflt" ;;
                3)
                    printf 'New value for %s: ' "$k" > "$TTY"
                    read -r new < "$TTY" || new=""
                    new="${new:-$cur}"
                    ;;
                *)
                    echo "unknown choice '$ans'; keeping current" > "$TTY"
                    new="$cur"
                    ;;
            esac
            set_collected "$k" "$new"
        done
    else
        # fresh conf: prompt for every known setting
        KNOWN_KEYS=$(awk -F= 'NF && $1 !~ /^#/ { print $1 }' "$SRC_DEFAULTS")
        for k in $KNOWN_KEYS; do
            dflt=$(get_default "$k")
            printf '%s [default: %s]: ' "$k" "$dflt" > "$TTY"
            read -r new < "$TTY" || new=""
            new="${new:-$dflt}"
            set_collected "$k" "$new"
        done
    fi
fi

# apply the collected values to the conf
if [ -f "$CONF" ]; then
    CHANGED=0
    EXISTING_KEYS=$(awk 'NF && $1 !~ /^#/ { k = $1; sub(/=.*/, "", k); print k }' "$CONF" | sort -u)
    for k in $EXISTING_KEYS; do
        key_exists "$k" || continue
        new=$(get_collected "$k")
        cur=$(get_current "$k")
        # non-interactive mode: never touch an existing conf
        if [ "$INTERACTIVE" -ne 1 ]; then
            new="$cur"
        fi
        if [ "$new" != "$cur" ]; then
            sed -i -e "s|^$k=.*|$k=$(conf_escape "$new")|" "$CONF"
            CHANGED=1
        fi
    done
    # Offer to append defaults for any new options detected in the defaults
    # file that the user's conf lacks. Prompt once, default yes.
    if [ "$INTERACTIVE" -eq 1 ]; then
        EXIST_LIST=$(mktemp)
        MISSING_LIST=$(mktemp)
        : > "$EXIST_LIST"
        : > "$MISSING_LIST"
        for k in $EXISTING_KEYS; do
            key_exists "$k" && echo "$k" >> "$EXIST_LIST"
        done
        for k in $(awk -F= 'NF && $1 !~ /^#/ { print $1 }' "$SRC_DEFAULTS"); do
            grep -qxF "$k" "$EXIST_LIST" || echo "$k" >> "$MISSING_LIST"
        done
        if [ -s "$MISSING_LIST" ]; then
            {
                echo
                echo "New options in defaults not in your conf:"
                sed 's/^/  /' "$MISSING_LIST"
                printf 'Add them? [Y/n]: '
            } > "$TTY"
            read -r ans < "$TTY" || ans=""
            case "$ans" in
                n|N|no|No|NO) : ;;
                *)
                    # emit the comment block + key line for each missing key
                    awk '
                        NR==FNR { miss[$1]=1; next }
                        /^#/ { buf = buf $0 "\n"; next }
                        NF {
                            k = $1; sub(/=.*/, "", k)
                            if (miss[k]) print buf $0
                            buf = ""
                            next
                        }
                        { buf = "" }
                    ' "$MISSING_LIST" "$SRC_DEFAULTS" >> "$CONF" && info "added new option(s) to $CONF"
                    ;;
            esac
        fi
        rm -f "$EXIST_LIST" "$MISSING_LIST"
    fi
    if [ "$CHANGED" -eq 1 ]; then
        info "updated $CONF"
    else
        info "config $CONF already exists — leaving it untouched"
    fi
else
    info "writing $CONF"
    {
        echo "# translate-subtitles options (generated by install.sh from $REF)"
        # emit the defaults file with any changed values replaced by the
        # collected (or current, non-interactive) values
        KNOWN_KEYS=$(awk -F= 'NF && $1 !~ /^#/ { print $1 }' "$SRC_DEFAULTS")
        NEW_CONF=$(mktemp)
        cp "$SRC_DEFAULTS" "$NEW_CONF"
        for k in $KNOWN_KEYS; do
            if [ "$INTERACTIVE" -eq 1 ]; then
                new=$(get_collected "$k")
            else
                new=$(get_default "$k")
            fi
            # skip keys that didn't change (sed would be a no-op)
            dflt=$(get_default "$k")
            if [ "$new" != "$dflt" ]; then
                sed -i -e "s|^$k=.*|$k=$(conf_escape "$new")|" "$NEW_CONF"
            fi
        done
        cat "$NEW_CONF"
        rm "$NEW_CONF"
    } > "$CONF"
fi
rm -f "$VALUES"

# ---- menu step --------------------------------------------------------------
MENU_HELP="add to $MENU_CONF:
  &Subtitle
  &Translate\tscript-binding translate_subtitles/toggle-translate\tchecked=get(\"user-data/translate-subtitles/enabled\", false)"

if [ -n "${MPV_TRANSLATE_SKIP_MENU:-}" ]; then
    info "skipping menu step (MPV_TRANSLATE_SKIP_MENU=1)"
elif ! command -v mpv >/dev/null 2>&1; then
    info "mpv not found on PATH — skipping menu step. To add the menu item manually:"
    echo "  $MENU_HELP"
else
    # idempotency: already injected?
    if [ -f "$MENU_CONF" ] && grep -q 'toggle-translate' "$MENU_CONF"; then
        info "menu.conf already contains the Translate item — nothing to do"
    else
        # should we generate a fresh menu or inject into the existing one?
        GEN=0
        if [ ! -f "$MENU_CONF" ] || ! grep -q '[^[:space:]]' "$MENU_CONF"; then
            GEN=1
        fi

        TMP=$(mktemp -d)
        trap 'rm -rf "$TMP"' EXIT

        if [ "$GEN" -eq 1 ]; then
            info "generating default menu from mpv via headless throwaway script"
            cat > "$TMP/dump-menu.lua" <<'LUA'
local f = io.open(os.getenv('DUMP_MENU_OUT'), 'w')
if f then
    f:write(mp.get_property('default-menu') or '')
    f:close()
end
mp.quit()
LUA
            DUMP="$TMP/default-menu"
            DUMP_MENU_OUT="$DUMP" timeout 20 mpv --no-config --no-video --vo=null --idle --script="$TMP/dump-menu.lua" >/dev/null 2>&1 || true
            if [ ! -s "$DUMP" ] || ! grep -q '&Subtitle' "$DUMP"; then
                die "could not generate the default menu from mpv (is a display-capable mpv available?). Scripts are installed; to finish manually:\n  $MENU_HELP"
            fi
            cp "$DUMP" "$TMP/menu-final"
        else
            cp "$MENU_CONF" "$TMP/menu-final"
        fi

        # backup once, never overwrite
        if [ -f "$MENU_CONF" ] && [ ! -f "$MENU_CONF.bak" ]; then
            cp "$MENU_CONF" "$MENU_CONF.bak"
            info "backed up existing menu.conf to $MENU_CONF.bak"
        fi

        # inject (awk): add the Translate line right after the first &Subtitle
        # header, indented the same as the section's first item (menu.conf uses
        # tabs; mixing a 4-space line breaks the parser's nesting logic).
        awk '
            /^[[:space:]]*&Subtitle/ && !done {
                print
                in_section = 1
                next
            }
            in_section && $0 ~ /[^[:space:]]/ {
                match($0, /^[[:space:]]*/)
                indent = substr($0, 1, RLENGTH)
                print indent "&Translate\tscript-binding translate_subtitles/toggle-translate\tchecked=get(\"user-data/translate-subtitles/enabled\", false)"
                done = 1
                in_section = 0
                print
                next
            }
            { print }
            END {
                if (!done) {
                    print "&Subtitle"
                    print "\t&Translate\tscript-binding translate_subtitles/toggle-translate\tchecked=get(\"user-data/translate-subtitles/enabled\", false)"
                }
            }
        ' "$TMP/menu-final" > "$TMP/menu-out"

        if ! grep -q 'toggle-translate' "$TMP/menu-out"; then
            die "menu injection failed (no &Subtitle section matched). Scripts are installed; see:\n  $MENU_HELP"
        fi

        cp "$TMP/menu-out" "$MENU_CONF"
        if [ "$GEN" -eq 1 ]; then
            info "wrote fresh menu.conf at $MENU_CONF"
        else
            info "injected Translate item into $MENU_CONF"
        fi
    fi
fi

info "done. Restart mpv to pick up the installation."
info "Config: $CONF"
