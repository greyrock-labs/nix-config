# Install one rendered secret with its owner and mode, and restart the units that read it. Run by the OpenBao agent after
# each render (openbao-agent.nix): <rendered file> <destination> <owner> <group> <mode> [unit...]
staged="$1" path="$2" owner="$3" group="$4" mode="$5"
shift 5

# The agent's staging directory is empty after a boot, so it renders everything anew. A file kept on the disk is then the
# same, and its readers, which started with it, need no restart.
if [ -f "$path" ] && [ ! -L "$path" ] && cmp -s "$staged" "$path"; then
  chown "$owner:$group" "$path"
  chmod "$mode" "$path"
  exit 0
fi

tmp="$path.openbao-tmp"
install -D -m "$mode" -o "$owner" -g "$group" "$staged" "$tmp"
mv -f "$tmp" "$path"
if [ $# -gt 0 ]; then
  systemctl try-restart --no-block "$@"
fi
