#!/bin/sh
# Third row of ccstatusline: tokens and cost (at API prices) used on this machine by all
# Claude accounts together: in the current 5-hour window (5h), since midnight (1d), in the
# last 7 days and in the last 30 days. Each account has its own 5-hour window; 5h adds up
# the current ones. hit is the share of today's input read from the prompt cache.
# ccusage reads the local logs; nothing goes online.
cat >/dev/null  # the status JSON on stdin is not needed

tmp=$(mktemp -d) || exit 0
trap 'rm -rf "$tmp"' EXIT
since=$(date -d '3 days ago' +%Y%m%d)
all=
for dir in "$HOME"/.rec/claude/accounts/*/config "$HOME/.claude"; do
  [ -d "$dir/projects" ] || continue
  all=${all:+$all,}$dir
  CLAUDE_CONFIG_DIR=$dir ccusage claude blocks --active --offline --json --since "$since" \
    </dev/null >"$(mktemp "$tmp/block.XXXXXX")" 2>/dev/null &
done
CLAUDE_CONFIG_DIR=$all ccusage claude daily --offline --json --since "$(date -d '29 days ago' +%Y%m%d)" </dev/null >"$tmp/days" 2>/dev/null
wait
cat "$tmp"/block.* >"$tmp/blocks" 2>/dev/null

jq -rn --slurpfile block "$tmp/blocks" --slurpfile days "$tmp/days" \
  --arg today "$(date +%F)" --arg week "$(date -d '6 days ago' +%F)" '
  def tok: if . >= 1e9 then "\(. / 1e8 | round / 10)B" elif . >= 1e7 then "\(. / 1e6 | round)M"
           elif . >= 1e6 then "\(. / 1e5 | round / 10)M" elif . >= 1e3 then "\(. / 1e3 | round)k" else "\(.)" end;
  def usd: if . >= 10 then "$\(round)" else "$\(. * 100 | round / 100)" end;
  def color($n): "\u001b[38;5;\($n)m\(.)\u001b[39m";
  # A coloured label, bright tokens, grey cost: the tokens are what matters.
  def part($label; $n): ($label | color($n)) + " " + (.t | tok | color(188)) + " " + (.c | usd | color(246));
  def total(f): {t: (map(.totalTokens) | add // 0), c: (map(f) | add // 0)};
  # Cache reads as a share of all input, as in prompt_cache.hit_ratio of Claude Code.
  def hit: (map(.cacheReadTokens) | add // 0) as $r | ($r + (map(.cacheCreationTokens + .inputTokens) | add // 0)) as $all
    | if $all == 0 then empty else ("hit" | color(110)) + " " + ($r / $all * 1000 | round | "\(. / 10 | floor).\(. % 10)%" | color(188)) end;
  if ($days | length) == 0 then "usage: no data" else
    [$days[0].daily[]?] as $m
    | [$m[] | select((.date // .period) == $today)] as $d
    | [ ([$block[].blocks[]?] | total(.costUSD) | part("5h"; 80)),
        ($d | total(.totalCost) | part("1d"; 114)),
        ([$m[] | select((.date // .period) >= $week)] | total(.totalCost) | part("7d"; 179)),
        ($m | total(.totalCost) | part("30d"; 176)),
        ($d | hit) ] | join("    ")
  end'
