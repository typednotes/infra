#!/usr/bin/env bash
# Typednotes project launcher. Keep this file identical across projects;
# commands, defaults and their descriptions live in the adjacent run.toml.
set -eo pipefail

root=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
cd -- "$root"
project=${root##*/}

colors() {
  heading='' accent='' muted='' error='' reset=''
  if [[ -t $1 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
    heading=$'\033[1;35m'
    accent=$'\033[1;36m'
    muted=$'\033[2m'
    error=$'\033[1;31m'
    reset=$'\033[0m'
  fi
}

die() {
  colors 2
  printf '%s%s: %s%s\n' "$error" "$project" "$1" "$reset" >&2
  exit 2
}

# The catalog uses a small TOML subset: named tables, bare keys, literal
# strings and basic strings without escapes. Only the selected command runs.
keys=() values=() descriptions=()
groups=(build test examples)

lookup() {
  local i
  for i in "${!keys[@]}"; do
    if [[ ${keys[i]} == "$1" ]]; then
      entry=$i
      return 0
    fi
  done
  return 1
}

targets_for() {
  local key name
  targets=()
  for key in "${keys[@]}"; do
    [[ $key == "$1/"* ]] || continue
    name=${key#*/}
    case $name in default|unavailable) continue ;; esac
    targets+=("$name")
  done
}

load_catalog() {
  local line group='' line_number=0 seen=' ' key value description
  local ignored='^[[:blank:]]*(#.*)?$'
  local table='^[[:blank:]]*\[(build|test|examples)\][[:blank:]]*(#.*)?$'
  local setting="^[[:blank:]]*([a-z][a-z0-9-]*)[[:blank:]]*=[[:blank:]]*('([^']+)'|\"([^\"\\\\]+)\")[[:blank:]]*(#[[:blank:]]*(.*))?$"
  [[ -r run.toml ]] || die 'Cannot read run.toml.'

  while IFS= read -r line || [[ -n $line ]]; do
    line_number=$((line_number + 1))
    line=${line%$'\r'}
    if [[ $line =~ $ignored ]]; then
      continue
    elif [[ $line =~ $table ]]; then
      group=${BASH_REMATCH[1]}
      [[ $seen != *" $group "* ]] || die "run.toml:$line_number: repeated [$group]."
      seen+="$group "
    elif [[ -n $group && $line =~ $setting ]]; then
      key=$group/${BASH_REMATCH[1]}
      value=${BASH_REMATCH[3]}${BASH_REMATCH[4]}
      description=${BASH_REMATCH[6]}
      if lookup "$key"; then die "run.toml:$line_number: repeated $key."; fi
      keys+=("$key")
      values+=("$value")
      descriptions+=("$description")
    else
      die "run.toml:$line_number: expected a task table or a key with a single-line, quoted value."
    fi
  done < run.toml

  for group in "${groups[@]}"; do
    targets_for "$group"
    if lookup "$group/unavailable"; then
      if [[ ${#targets[@]} != 0 ]] || lookup "$group/default"; then
        die "run.toml: [$group] cannot define both unavailable and runnable targets."
      fi
    else
      [[ ${#targets[@]} != 0 ]] || die "run.toml: [$group] needs targets or an unavailable reason."
      if lookup "$group/default"; then
        value=${values[entry]}
        case $value in default|unavailable) die "run.toml: invalid default for [$group]: $value." ;; esac
        lookup "$group/$value" || die "run.toml: unknown default for [$group]: $value."
      fi
    fi
  done
}

usage() {
  local group target default label
  colors 1
  printf '%s%s · project tasks%s\n\n' "$heading" "$project" "$reset"
  printf 'Usage: ./run.sh [--dry-run] [--no-prompt] [TASK [TARGET]] [-- ARGS...]\n'
  printf '       ./run.sh [TASK] --help\n\n'
  for group in "${groups[@]}"; do
    [[ -z $task || $task == "$group" ]] || continue
    printf '%s%s%s\n' "$accent" "$group" "$reset"
    if lookup "$group/unavailable"; then
      printf '  %s\n\n' "${values[entry]}"
      continue
    fi
    targets_for "$group"
    default=''
    if lookup "$group/default"; then default=${values[entry]}; fi
    for target in "${targets[@]}"; do
      lookup "$group/$target"
      label=''
      if [[ $target == "$default" ]]; then label=' (default: run.toml)'; fi
      printf '  %s%s%s%s\n' "$accent" "$target" "$reset" "$label"
      if [[ -n ${descriptions[entry]} ]]; then printf '    %s\n' "${descriptions[entry]}"; fi
      printf '    %s\n' "${values[entry]}"
    done
    printf '\n'
  done
  cat <<'HELP'
  -h, --help   Show tasks, targets, commands and configured defaults.
  --dry-run    Print the resolved command without running it.
  --no-prompt  Use the configured target default even in a terminal.
  -- ARGS...   Append arguments to the target command.

In a terminal, missing choices open a menu. Use ↑/↓ and Enter, or q to cancel.
Without a terminal, specify a task to run; omitted targets use run.toml.
An explicitly named target overrides the default. Commands run from this root.
Set NO_COLOR for plain text. TERM=dumb also disables the menus.

Examples:
  ./run.sh
  ./run.sh test --help
  ./run.sh --dry-run build
HELP
}

choose() {
  local title=$1 default=$2
  shift 2
  local options=("$@") count=$# current=0 start=0 rows=6 i key suffix marker
  for i in "${!options[@]}"; do
    if [[ ${options[i]} == "$default" ]]; then current=$i; fi
  done
  if ((count < rows)); then rows=$count; fi
  printf '%s%s%s  %s↑/↓ move · Enter select · q cancel%s\n' \
    "$heading" "$title" "$reset" "$muted" "$reset" >&2
  while true; do
    if ((current < start)); then start=$current; fi
    if ((current >= start + rows)); then start=$((current - rows + 1)); fi
    for ((i = start; i < start + rows; i++)); do
      marker=''
      if [[ ${options[i]} == "$default" ]]; then marker=' (default)'; fi
      if ((i == current)); then
        printf '  %s› %s%s%s\n' "$accent" "${options[i]}" "$marker" "$reset" >&2
      else
        printf '    %s%s\n' "${options[i]}" "$marker" >&2
      fi
    done
    IFS= read -rsn 1 key || return 130
    case $key in
      '') selection=${options[current]}; return 0 ;;
      q) return 130 ;;
      $'\033')
        IFS= read -rsn 1 -t 1 suffix || return 130
        case $suffix in
          '['|O)
            IFS= read -rsn 1 -t 1 key || return 130
            case $key in
              A) current=$(((current + count - 1) % count)) ;;
              B) current=$(((current + 1) % count)) ;;
            esac ;;
        esac ;;
    esac
    printf '\033[%dA\033[J' "$rows" >&2
  done
}

task='' target='' help=false preview=false prompt=false
if [[ -t 0 && -t 2 && ${TERM:-dumb} != dumb ]]; then prompt=true; fi
while (($#)); do
  case $1 in
    -h|--help) help=true ;;
    --dry-run) preview=true ;;
    --no-prompt) prompt=false ;;
    --) shift; break ;;
    -*) die "Unknown option '$1'; see ./run.sh --help." ;;
    *)
      if [[ -z $task ]]; then
        case $1 in
          build|test|examples) task=$1 ;;
          tests) task=test ;;
          example) task=examples ;;
          *) die "Unknown task '$1'; choose build, test or examples." ;;
        esac
      elif [[ -z $target && $1 =~ ^[a-z][a-z0-9-]*$ ]]; then
        target=$1
      else
        die "Unexpected argument '$1'; put command arguments after --."
      fi ;;
  esac
  shift
done

load_catalog
if $help; then usage; exit 0; fi
colors 2

if [[ -z $task ]]; then
  if $prompt; then
    available=()
    for group in "${groups[@]}"; do
      if ! lookup "$group/unavailable"; then available+=("$group"); fi
    done
    if [[ ${#available[@]} == 0 ]]; then usage; exit 0; fi
    choose "$project · choose a task" '' "${available[@]}" || exit "$?"
    task=$selection
  else
    (($# == 0)) || die 'Specify a task before --.'
    usage
    exit 0
  fi
fi

if lookup "$task/unavailable"; then die "$task: ${values[entry]}"; fi
if [[ -z $target ]]; then
  default=''
  if lookup "$task/default"; then default=${values[entry]}; fi
  if $prompt; then
    targets_for "$task"
    choose "$project · $task target" "$default" "${targets[@]}" || exit "$?"
    target=$selection
  else
    target=$default
    [[ -n $target ]] || die "Specify a target; see ./run.sh $task --help."
  fi
fi
case $target in default|unavailable) die "Unknown $task target '$target'; see ./run.sh $task --help." ;; esac
lookup "$task/$target" || die "Unknown $task target '$target'; see ./run.sh $task --help."
command=${values[entry]}
for argument in "$@"; do
  printf -v quoted '%q' "$argument"
  command+=" $quoted"
done

if $preview; then output=1; else output=2; fi
colors "$output"
printf '%s%s · %s/%s%s\n  %s%s%s\n' \
  "$heading" "$project" "$task" "$target" "$reset" "$accent" "$command" "$reset" >&"$output"
if $preview; then exit 0; fi
exec bash -o pipefail -c "$command"
