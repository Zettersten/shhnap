export interface MacRelease {
  version: string;
  tag: string;
  publishedAt: string;
  releaseUrl: string;
  dmgName: string;
  dmgUrl: string;
  checksumUrl: string;
}

const tagPattern = /^macos-v((0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*))$/;

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function compareVersions(a: string, b: string): number {
  const left = a.split('.').map(Number);
  const right = b.split('.').map(Number);
  for (let index = 0; index < 3; index += 1) {
    if (left[index] !== right[index]) return left[index] - right[index];
  }
  return 0;
}

function parseRelease(value: unknown, repositoryUrl: string): MacRelease | null {
  if (!isObject(value) || value.draft !== false || typeof value.tag_name !== 'string') return null;
  const match = tagPattern.exec(value.tag_name);
  if (!match || typeof value.published_at !== 'string' || !Number.isFinite(Date.parse(value.published_at))) {
    return null;
  }

  const tag = value.tag_name;
  const version = match[1];
  const dmgName = `Shnapp-macos-${version}-arm64.dmg`;
  const assets = Array.isArray(value.assets) ? value.assets : [];
  const dmg = assets.find((asset) => isObject(asset) && asset.name === dmgName);
  const checksum = assets.find((asset) => isObject(asset) && asset.name === `${dmgName}.sha256`);
  if (!isObject(dmg) || !isObject(checksum)) return null;

  const base = `${repositoryUrl}/releases/download/${tag}/`;
  if (dmg.browser_download_url !== `${base}${dmgName}` ||
      checksum.browser_download_url !== `${base}${dmgName}.sha256`) {
    return null;
  }

  return {
    version,
    tag,
    publishedAt: value.published_at,
    releaseUrl: `${repositoryUrl}/releases/tag/${tag}`,
    dmgName,
    dmgUrl: `${base}${dmgName}`,
    checksumUrl: `${base}${dmgName}.sha256`,
  };
}

/** The newest published macOS release with a matching DMG and checksum, or null. */
export function parseMacRelease(releases: unknown, repositoryUrl: string): MacRelease | null {
  if (!Array.isArray(releases)) return null;
  const candidates = releases
    .map((release) => parseRelease(release, repositoryUrl))
    .filter((release): release is MacRelease => release !== null)
    .sort((a, b) => compareVersions(b.version, a.version));
  return candidates[0] ?? null;
}
