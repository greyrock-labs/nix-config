# Over SSH, fish's Ctrl+V (fish_clipboard_paste) reads the clipboard of this machine, which is not the one in front
# of the owner. Ask the terminal for its clipboard instead (OSC 52; Ghostty answers with clipboard-read = allow).
if set -q SSH_CONNECTION
    function fish_clipboard_paste
        set -l data (__ssh_osc52_read | string collect -N)
        string length -q -- "$data"; or return 1
        __fish_paste $data
    end

    function __ssh_osc52_read
        # Raw mode so the reply is not echoed; give up after 1 s (a reply ending in ESC \ instead of BEL ends this way,
        # and bash keeps what it read).
        set -l saved (stty -g </dev/tty)
        stty raw -echo </dev/tty
        printf '\e]52;c;?\a' >/dev/tty
        set -l reply (bash -c 'IFS= read -r -t 1 -d $'"'"'\a'"'"' r </dev/tty; printf %s "$r"' | string collect -N)
        stty $saved </dev/tty
        # The reply is ESC ] 52 ; c ; BASE64 followed by BEL or ESC \.
        string replace -r '^.*?\]52;[^;]*;' '' -- $reply | string replace -r '\e\\\\$' '' | base64 -d 2>/dev/null
    end
end
