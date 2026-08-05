#!/usr/bin/env bash
input=$(cat)

model=$(echo "$input"        | jq -r '.model.display_name // "Claude"')
cwd=$(echo "$input"          | jq -r '.workspace.current_dir // .cwd // empty')
used=$(echo "$input"         | jq -r '.context_window.used_percentage // empty')
session_pct=$(echo "$input"  | jq -r '.rate_limits.five_hour.used_percentage // empty')
session_resets=$(echo "$input" | jq -r '.rate_limits.five_hour.resets_at // empty')
weekly_pct=$(echo "$input"     | jq -r '.rate_limits.seven_day.used_percentage // empty')
weekly_resets=$(echo "$input"  | jq -r '.rate_limits.seven_day.resets_at // empty')
total_ms=$(echo "$input"     | jq -r '.cost.total_duration_ms // empty')

# Colors
reset="\033[0m"
green="\033[0;32m"
yellow="\033[0;33m"
red="\033[0;31m"
cyan="\033[0;36m"
magenta="\033[0;35m"
dim="\033[2m"

color_for() {
  local val=$1
  if   [ "$val" -ge 70 ]; then printf "%s" "$red"
  elif [ "$val" -ge 40 ]; then printf "%s" "$yellow"
  else printf "%s" "$green"
  fi
}

# Bar: N chars, = filled · - empty
make_bar() {
  local pct=$1 width=$2
  local filled=$(( pct * width / 100 ))
  local empty=$(( width - filled ))
  local bar=""
  for i in $(seq 1 $filled); do bar="${bar}="; done
  for i in $(seq 1 $empty);  do bar="${bar}-"; done
  printf "%s" "$bar"
}

# Truncate a string to at most $2 chars, adding an ellipsis when cut
truncate() {
  local str=$1 max=$2
  if [ "${#str}" -gt "$max" ]; then
    printf "%s…" "${str:0:$((max - 1))}"
  else
    printf "%s" "$str"
  fi
}

# Convert ISO 8601 or epoch to Unix timestamp
to_epoch() {
  local val=$1
  if [[ "$val" =~ ^[0-9]+$ ]]; then
    printf "%s" "$val"
  else
    # ISO 8601 → epoch (macOS)
    local clean="${val%%Z*}"
    clean="${clean%%+*}"
    date -jf "%Y-%m-%dT%H:%M:%S" "$clean" +%s 2>/dev/null && return
    # fallback (Linux)
    date -d "$val" +%s 2>/dev/null
  fi
}

# Reset time as clock: "23:00" / "mañana 16:00" / "jue 16:00"
reset_at() {
  local raw=$1
  local epoch; epoch=$(to_epoch "$raw")
  [ -z "$epoch" ] && return
  local now; now=$(date +%s)
  local reset_hm; reset_hm=$(date -r "$epoch" +"%H:%M" 2>/dev/null || date -d "@$epoch" +"%H:%M")
  local today_start; today_start=$(date -v0H -v0M -v0S +%s 2>/dev/null || date -d "today 00:00:00" +%s)
  local days_away=$(( (epoch - today_start) / 86400 ))
  if [ "$days_away" -le 0 ]; then
    printf "%s" "$reset_hm"
  elif [ "$days_away" -eq 1 ]; then
    printf "mañana %s" "$reset_hm"
  else
    local day_name; day_name=$(date -r "$epoch" +"%a" 2>/dev/null || date -d "@$epoch" +"%a")
    printf "%s %s" "$day_name" "$reset_hm"
  fi
}

sep() { printf "  ${dim}|${reset}  "; }

# Current git branch (skips optional locks so this never contends with a
# concurrent git command in the same repo)
get_branch() {
  [ -n "$cwd" ] || return
  git -C "$cwd" --no-optional-locks rev-parse --is-inside-work-tree >/dev/null 2>&1 || return
  git -C "$cwd" --no-optional-locks branch --show-current 2>/dev/null
}
branch=$(get_branch)

# Responsive layout: the statusline command has no tty on stdin/stdout (its
# I/O is piped to/from Claude Code), but `tput` still reaches the real
# terminal via the process's controlling tty, so this reads the actual
# window width rather than the pipe. Falls back to a mid-size default when
# no controlling terminal is available (e.g. run outside an interactive
# shell) so the line still renders instead of erroring out.
width=$(tput cols 2>/dev/null)
[[ "$width" =~ ^[0-9]+$ ]] || width=100

if   [ "$width" -ge 120 ]; then tier=wide
elif [ "$width" -ge 90 ];  then tier=medium
elif [ "$width" -ge 60 ];  then tier=compact
else                             tier=minimal
fi

# ◆ Model (minimal tier keeps just the first word, e.g. "Claude")
model_display=$model
[ "$tier" = "minimal" ] && model_display=${model%% *}
printf "${cyan}◆ ${model_display}${reset}"

# Context usage: bar + % on wide/medium, bare % on compact/minimal
if [ -n "$used" ]; then
  used_int=$(printf "%.0f" "$used")
  c=$(color_for "$used_int")
  case "$tier" in
    wide)   bar=$(make_bar "$used_int" 10); printf "  ${c}${bar} ${used_int}%%${reset}" ;;
    medium) bar=$(make_bar "$used_int" 6);  printf "  ${c}${bar} ${used_int}%%${reset}" ;;
    *)                                      printf "  ${c}ctx ${used_int}%%${reset}" ;;
  esac
fi

# 5h/7d rate limits: separate segments with reset clocks on wide, separate
# without clocks on medium, one combined segment on compact, dropped on
# minimal (narrow terminals keep only what identifies the session).
if [ "$tier" != "minimal" ]; then
  if [ "$tier" = "compact" ]; then
    if [ -n "$session_pct" ] || [ -n "$weekly_pct" ]; then
      sep
      [ -n "$session_pct" ] && { c=$(color_for "$(printf '%.0f' "$session_pct")"); printf "${c}5h:%.0f%%${reset}" "$session_pct"; }
      [ -n "$session_pct" ] && [ -n "$weekly_pct" ] && printf " "
      [ -n "$weekly_pct" ]  && { c=$(color_for "$(printf '%.0f' "$weekly_pct")");  printf "${c}7d:%.0f%%${reset}" "$weekly_pct"; }
    fi
  else
    if [ -n "$session_pct" ]; then
      ses_int=$(printf "%.0f" "$session_pct")
      c=$(color_for "$ses_int")
      time_str=""
      if [ "$tier" = "wide" ] && [ -n "$session_resets" ] && [ "$session_resets" != "null" ]; then
        time_str=" (↺ $(reset_at "$session_resets"))"
      fi
      sep
      printf "${c}5h: ${ses_int}%%${reset}${dim}${time_str}${reset}"
    fi

    if [ -n "$weekly_pct" ]; then
      wk_int=$(printf "%.0f" "$weekly_pct")
      c=$(color_for "$wk_int")
      wk_time=""
      if [ "$tier" = "wide" ] && [ -n "$weekly_resets" ] && [ "$weekly_resets" != "null" ]; then
        wk_time=" (↺ $(reset_at "$weekly_resets"))"
      fi
      sep
      printf "${c}7d: ${wk_int}%%${reset}${dim}${wk_time}${reset}"
    fi
  fi
fi

# Git branch, truncated tighter as the terminal narrows
if [ -n "$branch" ]; then
  case "$tier" in
    wide)    branch_max=40 ;;
    medium)  branch_max=28 ;;
    compact) branch_max=18 ;;
    *)       branch_max=12 ;;
  esac
  sep
  printf "${magenta}⎇ $(truncate "$branch" "$branch_max")${reset}"
fi

# Session duration (wide/medium only)
if [ -n "$total_ms" ] && [ "$tier" != "compact" ] && [ "$tier" != "minimal" ]; then
  total_s=$(( total_ms / 1000 ))
  if   [ $total_s -lt 60 ];   then dur="${total_s}s"
  elif [ $total_s -lt 3600 ]; then dur="$(( total_s / 60 ))m"
  else                              dur="$(( total_s / 3600 ))h$(( (total_s % 3600) / 60 ))m"
  fi
  sep
  printf "${dim}${dur}${reset}"
fi
