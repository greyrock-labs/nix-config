# Distribution defaults (on CachyOS these came from its fish config package)
source ~/.config/fish/distro-defaults.fish

# Disable the fish greeting message
set fish_greeting ""

# 1Password CLI plugins
if test -f ~/.config/op/plugins.sh
    source ~/.config/op/plugins.sh
end
