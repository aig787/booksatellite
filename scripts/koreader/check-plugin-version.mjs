#!/usr/bin/env node

// Fails a release when the KOReader plugin changed since the previous release
// tag but PLUGIN_VERSION did not move forward. Devices only download a plugin
// whose version differs from theirs, so an unchanged version ships nothing.
// Usage: check-plugin-version.mjs [previous-tag | --release-tag vX.Y.Z]
// Adapted from BookOrbit's KOReader release guard.

import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const PLUGIN_DIR = "koreader-plugin/bookorbit-edge.koplugin";
const MAIN_LUA = `${PLUGIN_DIR}/main.lua`;
const STABLE_TAG = /^v(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)$/;

const git = (args, cwd) => execFileSync("git", args, { cwd, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] }).trim();

export const readVersion = (source) => source.match(/^local PLUGIN_VERSION = "([^"]+)"/m)?.[1] ?? null;

const parts = (version) => version.split(/[.-]/).map((part) => (/^\d+$/.test(part) ? Number(part) : part));

export const isNewer = (next, previous) => {
  const a = parts(next);
  const b = parts(previous);
  for (let i = 0; i < Math.max(a.length, b.length); i += 1) {
    const x = a[i] ?? 0;
    const y = b[i] ?? 0;
    if (x === y) continue;
    if (typeof x === "number" && typeof y === "number") return x > y;
    return String(x) > String(y);
  }
  return false;
};

export const checkPluginVersion = ({ cwd = process.cwd(), previousTag, releaseTag } = {}) => {
  const current = readVersion(git(["show", `HEAD:${MAIN_LUA}`], cwd));
  if (!current) {
    return { ok: false, message: `${MAIN_LUA} has no PLUGIN_VERSION.` };
  }
  if (releaseTag && (!STABLE_TAG.test(releaseTag) || releaseTag !== `v${current}`)) {
    return { ok: false, message: `Release tag ${releaseTag} must match PLUGIN_VERSION as vX.Y.Z (expected v${current}).` };
  }

  // A tag build is already at the new tag. Comparing that tag to HEAD would
  // report no changes and let a reused version pass the release check.
  const tag = previousTag ?? git(["tag", "--merged", "HEAD", "--list", "v*", "--sort=-version:refname"], cwd)
    .split("\n")
    .find((candidate) => candidate !== releaseTag && STABLE_TAG.test(candidate));
  if (!tag) {
    return { ok: true, message: "No previous stable release tag to compare." };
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
