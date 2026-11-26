#!/usr/bin/env node
// Reads an upstream Paperclip release from GitHub and GHCR, and optionally
// pins the Dockerfile to it.
//
//   node scripts/upstream.mjs current          the release the Dockerfile pins
//   node scripts/upstream.mjs latest           the newest stable GitHub release
//   node scripts/upstream.mjs info <version>   digest, build stamp, Node version
//   node scripts/upstream.mjs apply <version>  rewrite the Dockerfile pins
//
// `info` and `apply` read the image's amd64 config from the registry, so
// nothing is pulled.
import { readFileSync, writeFileSync } from "node:fs";

const REPO = "paperclipai/paperclip";
const DOCKERFILE = new URL("../Dockerfile", import.meta.url);

async function getJson(url, headers = {}) {
  const res = await fetch(url, { headers: { "user-agent": "paperclip-flux", ...headers } });
  if (!res.ok) throw new Error(`${url}: HTTP ${res.status}`);
  return res.json();
}

async function latestRelease() {
  const headers = process.env.GITHUB_TOKEN ? { authorization: `Bearer ${process.env.GITHUB_TOKEN}` } : {};
  const rel = await getJson(`https://api.github.com/repos/${REPO}/releases/latest`, headers);
  if (rel.prerelease || rel.draft) throw new Error(`latest release ${rel.tag_name} is not stable`);
  const version = rel.tag_name.replace(/^v/, "");
  if (!/^\d{4}\.\d{4}\.\d+$/.test(version)) throw new Error(`unexpected tag ${rel.tag_name}`);
  return version;
}

async function info(version) {
  const { token } = await getJson(`https://ghcr.io/token?scope=repository:${REPO}:pull`);
  const auth = { authorization: `Bearer ${token}` };
  const accept = "application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json";
  const res = await fetch(`https://ghcr.io/v2/${REPO}/manifests/${version}`, { headers: { ...auth, accept } });
  if (!res.ok) throw new Error(`ghcr.io/${REPO}:${version}: HTTP ${res.status}`);
  const digest = res.headers.get("docker-content-digest");
  const index = await res.json();
  const amd64 = (index.manifests ?? []).find((m) => m.platform?.os === "linux" && m.platform?.architecture === "amd64");
  if (!amd64) throw new Error(`${version} has no linux/amd64 image`);
  const manifest = await getJson(`https://ghcr.io/v2/${REPO}/manifests/${amd64.digest}`, {
    ...auth,
    accept: "application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json",
  });
  const config = await getJson(`https://ghcr.io/v2/${REPO}/blobs/${manifest.config.digest}`, auth);
  const env = Object.fromEntries((config.config?.Env ?? []).map((e) => [e.slice(0, e.indexOf("=")), e.slice(e.indexOf("=") + 1)]));
  const out = {
    PAPERCLIP_VERSION: version,
    UPSTREAM_DIGEST: digest,
    PAPERCLIP_BUILD_VERSION: env.PAPERCLIP_BUILD_VERSION ?? "",
    PAPERCLIP_BUILD_COMMIT: env.PAPERCLIP_BUILD_COMMIT ?? "",
    NODE_VERSION: env.NODE_VERSION ?? "",
    UPSTREAM_COMPRESSED_MB: String(Math.round(manifest.layers.reduce((s, l) => s + l.size, 0) / 1e6)),
  };
  for (const [k, v] of Object.entries(out)) if (!v) throw new Error(`${version}: could not read ${k}`);
  return out;
}

function current() {
  const m = readFileSync(DOCKERFILE, "utf8").match(/^ARG PAPERCLIP_VERSION=(\S+)$/m);
  if (!m) throw new Error("Dockerfile has no ARG PAPERCLIP_VERSION=");
  return m[1];
}

function apply(values) {
  let text = readFileSync(DOCKERFILE, "utf8");
  const set = (re, line) => {
    if (!re.test(text)) throw new Error(`Dockerfile: no line matching ${re}`);
    text = text.replace(re, line);
  };
  set(/^ARG PAPERCLIP_VERSION=\S+$/m, `ARG PAPERCLIP_VERSION=${values.PAPERCLIP_VERSION}`);
  set(/^ARG UPSTREAM_DIGEST=\S+$/m, `ARG UPSTREAM_DIGEST=${values.UPSTREAM_DIGEST}`);
  set(/^ARG PAPERCLIP_BUILD_VERSION=\S+$/m, `ARG PAPERCLIP_BUILD_VERSION=${values.PAPERCLIP_BUILD_VERSION}`);
  set(/^ARG PAPERCLIP_BUILD_COMMIT=\S+$/m, `ARG PAPERCLIP_BUILD_COMMIT=${values.PAPERCLIP_BUILD_COMMIT}`);
  set(/^FROM node:\S+-trixie-slim$/m, `FROM node:${values.NODE_VERSION}-trixie-slim`);
  writeFileSync(DOCKERFILE, text);
}

const [cmd, arg] = process.argv.slice(2);
const print = (o) => console.log(Object.entries(o).map(([k, v]) => `${k}=${v}`).join("\n"));
try {
  if (cmd === "current") console.log(current());
  else if (cmd === "latest") console.log(await latestRelease());
  else if (cmd === "info" && arg) print(await info(arg));
  else if (cmd === "apply" && arg) { const v = await info(arg); apply(v); print(v); }
  else { console.error("usage: upstream.mjs current | latest | info <version> | apply <version>"); process.exit(2); }
} catch (err) {
  console.error(err.message);
  process.exit(1);
}
