#!/usr/bin/env bash
input=$(cat)

model=$(echo "$input"        | jq -r '.model.display_name // "Claude"')
used=$(echo "$input"         | jq -r '.context_window.used_percentage // empty')
session_pct=$(echo "$input"  | jq -r '.rate_limits.five_hour.used_percentage // empty')
session_resets=$(echo "$input" | jq -r '.rate_limits.five_hour.resets_at // empty')
weekly_pct=$(echo "$input"     | jq -r '.rate_limits.seven_day.used_percentage // empty')
weekly_resets=$(echo "$input"  | jq -r '.rate_limits.seven_day.resets_at // empty')
total_ms=$(echo "$input"     | jq -r '.cost.total_duration_ms // empty')
cwd=$(echo "$input"          | jq -r '.workspace.current_dir // .cwd // empty')

# Colors
reset="\033[0m"
green="\033[0;32m"
yellow="\033[0;33m"
red="\033[0;31m"
cyan="\033[0;36m"
dim="\033[2m"

color_for() {
  local val=$1
  if   [ "$val" -ge 70 ]; then printf "%s" "$red"
  elif [ "$val" -ge 40 ]; then printf "%s" "$yellow"
  else printf "%s" "$green"
  fi
}

# Bar: 10 chars, = filled, - empty
make_bar() {
  local pct=$1 width=10
  local filled=$(( pct * width / 100 ))
  local empty=$(( width - filled ))
  local bar=""
  for i in $(seq 1 $filled); do bar="${bar}="; done
  for i in $(seq 1 $empty);  do bar="${bar}-"; done
  printf "%s" "$bar"
}

# Convert ISO 8601 or epoch to Unix timestamp
to_epoch() {
  local val=$1
  if [[ "$val" =~ ^[0-9]+$ ]]; then
    printf "%s" "$val"
  else
    local clean="${val%%Z*}"
    clean="${clean%%+*}"
    date -jf "%Y-%m-%dT%H:%M:%S" "$clean" +%s 2>/dev/null && return
    date -d "$val" +%s 2>/dev/null
  fi
}

# Reset time as relative clock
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
    printf "tomorrow %s" "$reset_hm"
  else
    local day_name; day_name=$(date -r "$epoch" +"%a" 2>/dev/null || date -d "@$epoch" +"%a")
    printf "%s %s" "$day_name" "$reset_hm"
  fi
}

sep() { printf "  ${dim}|${reset}  "; }

# Git branch (per working directory / worktree)
if [ -n "$cwd" ]; then
  branch=$(git -C "$cwd" rev-parse --abbrev-ref HEAD 2>/dev/null)
  if [ -n "$branch" ]; then
    dirty=""
    [ -n "$(git -C "$cwd" status --porcelain 2>/dev/null)" ] && dirty="${yellow}*${reset}"
    printf "${green}⎇ ${branch}${reset}${dirty}"
    sep
  fi
fi

# Model name
printf "${cyan}◆ ${model}${reset}"

# Context window bar
if [ -n "$used" ]; then
  used_int=$(printf "%.0f" "$used")
  c=$(color_for "$used_int")
  bar=$(make_bar "$used_int")
  printf "  ${c}${bar} ${used_int}%%${reset}"
fi

# 5h rate limit
if [ -n "$session_pct" ]; then
  ses_int=$(printf "%.0f" "$session_pct")
  c=$(color_for "$ses_int")
  time_str=""
  if [ -n "$session_resets" ] && [ "$session_resets" != "null" ]; then
    time_str=" (↺ $(reset_at "$session_resets"))"
  fi
  sep
  printf "${c}5h: ${ses_int}%%${reset}${dim}${time_str}${reset}"
fi

# 7d rate limit
if [ -n "$weekly_pct" ]; then
  wk_int=$(printf "%.0f" "$weekly_pct")
  c=$(color_for "$wk_int")
  wk_time=""
  if [ -n "$weekly_resets" ] && [ "$weekly_resets" != "null" ]; then
    wk_time=" (↺ $(reset_at "$weekly_resets"))"
  fi
  sep
  printf "${c}7d: ${wk_int}%%${reset}${dim}${wk_time}${reset}"
fi

# Session duration
if [ -n "$total_ms" ]; then
  total_s=$(( total_ms / 1000 ))
  if   [ $total_s -lt 60 ];   then dur="${total_s}s"
  elif [ $total_s -lt 3600 ]; then dur="$(( total_s / 60 ))m"
  else                              dur="$(( total_s / 3600 ))h$(( (total_s % 3600) / 60 ))m"
  fi
  sep
  printf "${dim}${dur}${reset}"
fi
