#!/usr/bin/env node

// Fails a release when the KOReader plugin changed since the previous release
// tag but PLUGIN_VERSION did not move forward. Devices only download a plugin
// whose version differs from theirs, so an unchanged version ships nothing.
// Usage: check-plugin-version.mjs [previous-tag | --release-tag vX.Y.Z]
// Adapted from BookOrbit's KOReader release guard.

import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const PLUGIN_DIR = "koreader-plugin/booksatellite.koplugin";
const MAIN_LUA = `${PLUGIN_DIR}/main.lua`;
const VERSION = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-rc\.([1-9]\d*))?$/;

const git = (args, cwd) => execFileSync("git", args, { cwd, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] }).trim();

export const readVersion = (source) => source.match(/^local PLUGIN_VERSION = "([^"]+)"/m)?.[1] ?? null;

const parts = (version) => {
  const match = VERSION.exec(version);
  if (!match) return null;
  return [Number(match[1]), Number(match[2]), Number(match[3]), Number(match[4] ?? Infinity)];
};

export const isNewer = (next, previous) => {
  const a = parts(next);
  const b = parts(previous);
  if (!a || !b) return false;
  for (let i = 0; i < a.length; i += 1) {
    if (a[i] !== b[i]) return a[i] > b[i];
  }
  return false;
};

export const checkPluginVersion = ({ cwd = process.cwd(), previousTag, releaseTag } = {}) => {
  const current = readVersion(git(["show", `HEAD:${MAIN_LUA}`], cwd));
  if (!current) {
    return { ok: false, message: `${MAIN_LUA} has no PLUGIN_VERSION.` };
  }
  if (!VERSION.test(current)) {
    return { ok: false, message: `Invalid PLUGIN_VERSION ${current}. Use X.Y.Z or X.Y.Z-rc.N.` };
  }
  if (releaseTag && releaseTag !== `v${current}`) {
    return { ok: false, message: `Release tag ${releaseTag} must match PLUGIN_VERSION (expected v${current}).` };
  }

  // Compare stable releases against stable tags. An RC must also advance
  // past the earlier candidates for its target, including double-digit RCs.
  const priorTag = () => {
    let best;
    const tags = git(["tag", "--merged", "HEAD", "--list", "v*"], cwd).split("\n");
    for (const tag of tags) {
      const version = tag.slice(1);
      if (tag === releaseTag || !VERSION.test(version)) continue;
      if (version.includes("-rc.") && (!current.includes("-rc.") || version.split("-")[0] !== current.split("-")[0])) continue;
      if (!best || isNewer(version, best.slice(1))) best = tag;
    }
    return best;
  };
  const tag = previousTag ?? priorTag();
  if (!tag) {
    return { ok: true, message: "No previous release tag to compare." };
  }

  const changed = git(["diff", "--name-only", tag, "HEAD", "--", PLUGIN_DIR], cwd);
  if (!changed) {
    return { ok: true, message: `The KOReader plugin is unchanged since ${tag}.` };
  }

  let previous = null;
  try {
    previous = readVersion(git(["show", `${tag}:${MAIN_LUA}`], cwd));
  } catch {
    previous = null;
  }
  if (!previous) {
    return { ok: true, message: `The KOReader plugin is new since ${tag}, at ${current}.` };
  }
  if (!isNewer(current, previous)) {
    const files = changed.split("\n").length;
    return {
      ok: false,
      message:
        `${files} file(s) under ${PLUGIN_DIR} changed since ${tag}, but PLUGIN_VERSION is ${current} (was ${previous}). ` +
        `Raise PLUGIN_VERSION in ${MAIN_LUA} so devices download the new plugin.`,
    };
  }
  return { ok: true, message: `KOReader plugin ${previous} -> ${current} since ${tag}.` };
};

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const [arg, tag] = process.argv.slice(2);
  if (arg === "--release-tag" && !tag) {
    console.error("Usage: check-plugin-version.mjs --release-tag vX.Y.Z");
    process.exit(2);
  }
  const result = checkPluginVersion(arg === "--release-tag" ? { releaseTag: tag } : { previousTag: arg });
  if (result.ok) {
    console.log(result.message);
  } else {
    console.error(`::error::${result.message}`);
    process.exit(1);
  }
}
