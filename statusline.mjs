#!/usr/bin/env node
import { execFileSync } from "node:child_process";
let raw = "";
process.stdin.setEncoding("utf8");
process.stdin.on("data", (chunk) => (raw += chunk));
process.stdin.on("end", () => {
  const d = JSON.parse(raw);

  const reset = "\x1b[0m";
  const green = "\x1b[32m";
  const yellow = "\x1b[33m";
  const red = "\x1b[31m";
  const cyan = "\x1b[36m";
  const dim = "\x1b[2m";

  const colorFor = (pct) => (pct >= 70 ? red : pct >= 40 ? yellow : green);

  const makeBar = (pct) => {
    const filled = Math.round((pct / 100) * 10);
    return "=".repeat(filled) + "-".repeat(10 - filled);
  };

  const resetAt = (v) => {
    if (!v || v === "null") return "";
    const t = typeof v === "number"
      ? new Date(v < 1e12 ? v * 1000 : v)
      : new Date(v);
    if (isNaN(t)) return "";
    const now = new Date();
    const diffDays = Math.floor((t - new Date(now.getFullYear(), now.getMonth(), now.getDate())) / 86400000);
    const hm = t.toLocaleTimeString("es-ES", { hour: "2-digit", minute: "2-digit" });
    if (diffDays <= 0) return hm;
    if (diffDays === 1) return `tomorrow ${hm}`;
    return `${t.toLocaleDateString("en", { weekday: "short" })} ${hm}`;
  };

  const fmtDuration = (ms) => {
    const s = Math.floor(ms / 1000);
    if (s < 60) return `${s}s`;
    if (s < 3600) return `${Math.floor(s / 60)}m`;
    return `${Math.floor(s / 3600)}h${Math.floor((s % 3600) / 60)}m`;
  };

  const sep = `  ${dim}|${reset}  `;
  const parts = [];

  // Git branch (per working directory / worktree)
  const cwd = d.workspace?.current_dir || d.cwd || process.cwd();
  const git = (args) =>
    execFileSync("git", args, { cwd, stdio: ["ignore", "pipe", "ignore"] })
      .toString()
      .trim();
  try {
    const branch = git(["rev-parse", "--abbrev-ref", "HEAD"]);
    if (branch) {
      let dirty = "";
      try {
        if (git(["status", "--porcelain"])) dirty = `${yellow}*${reset}`;
      } catch {}
      parts.push(`${green}⎇ ${branch}${reset}${dirty}`);
    }
  } catch {}

  // Model
  const model = d.model?.display_name || "Claude";
  parts.push(`${cyan}◆ ${model}${reset}`);

  // Context bar
  const used = d.context_window?.used_percentage;
  if (used != null) {
    const pct = Math.round(used);
    parts.push(`${colorFor(pct)}${makeBar(pct)} ${pct}%${reset}`);
  }

  // 5h rate limit
  const s5 = d.rate_limits?.five_hour;
  if (s5?.used_percentage != null) {
    const pct = Math.round(s5.used_percentage);
    const rst = s5.resets_at ? ` (↺ ${resetAt(s5.resets_at)})` : "";
    parts.push(`${colorFor(pct)}5h: ${pct}%${reset}${dim}${rst}${reset}`);
  }

  // 7d rate limit
  const s7 = d.rate_limits?.seven_day;
  if (s7?.used_percentage != null) {
    const pct = Math.round(s7.used_percentage);
    const rst = s7.resets_at ? ` (↺ ${resetAt(s7.resets_at)})` : "";
    parts.push(`${colorFor(pct)}7d: ${pct}%${reset}${dim}${rst}${reset}`);
  }

  // Session duration
  const durMs = d.cost?.total_duration_ms;
  if (durMs != null) {
    parts.push(`${dim}${fmtDuration(durMs)}${reset}`);
  }

  process.stdout.write(parts.join(sep));
});
