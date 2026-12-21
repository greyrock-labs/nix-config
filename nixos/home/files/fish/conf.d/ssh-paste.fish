# Over SSH, fish's Ctrl+V (fish_clipboard_paste) reads the clipboard of this machine, which is not the one in front
# of the owner. Ask the terminal for its clipboard instead (OSC 52; Ghostty answers with clipboard-read = allow).
if set -q SSH_CONNECTION
    function fish_clipboard_paste
        set -l data (__ssh_osc52_read | string collect -N)
        string length -q -- "$data"; or return 1
        __fish_paste $data
    end

    function __ssh_osc52_read
        # Raw mode so the reply is not echoed. Read it a byte at a time and stop at its end, BEL or ESC \ (Ghostty
        # sends ESC \); give up after 1 s without a byte.
        set -l saved (stty -g </dev/tty)
        stty raw -echo </dev/tty
        printf '\e]52;c;?\a' >/dev/tty
        set -l reply (bash -c 'printf -v bel "\a"; printf -v esc "\033"; r=; p=; while IFS= read -r -n1 -t 1 -d "" c; do r+=$c; [[ $c == "$bel" || ( $p == "$esc" && ${#r} -gt 2 ) ]] && break; p=$c; done </dev/tty; printf %s "$r"' | string collect -N)
        stty $saved </dev/tty
        # The reply is ESC ] 52 ; c ; BASE64 followed by BEL or ESC \.
        string replace -r '^.*?\]52;[^;]*;' '' -- $reply | string replace -r '\e\\\\$' '' | base64 -d 2>/dev/null
    end
end
