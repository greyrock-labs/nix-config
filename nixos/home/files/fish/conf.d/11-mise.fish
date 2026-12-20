set -gx MISE_FISH_AUTO_ACTIVATE 0

if type -q mise
  if test "$VSCODE_RESOLVING_ENVIRONMENT" = 1
    command mise activate fish --shims | source
  else if status is-interactive
    command mise activate fish | source
  else
    command mise activate fish --shims | source
  end
end

# Interactive only: fnox loads secrets on directory change, and in non-interactive
# shells fnox resolves to the mise shim, which adds about a second to every fish -c
if status is-interactive; and type -q fnox
  command fnox activate fish | source
end
