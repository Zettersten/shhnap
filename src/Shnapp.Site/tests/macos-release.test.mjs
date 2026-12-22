import assert from 'node:assert/strict';
import test from 'node:test';
import { parseMacRelease } from '../src/lib/macos-release.ts';

const repo = 'https://github.com/Zettersten/shhnap';

function macRelease(version, overrides = {}) {
  const tag = `macos-v${version}`;
  const dmg = `Shnapp-macos-${version}-arm64.dmg`;
  return {
    tag_name: tag,
    draft: false,
    published_at: '2026-12-20T10:00:00Z',
    assets: [
      { name: dmg, browser_download_url: `${repo}/releases/download/${tag}/${dmg}` },
      { name: `${dmg}.sha256`, browser_download_url: `${repo}/releases/download/${tag}/${dmg}.sha256` },
    ],
    ...overrides,
  };
}

const windowsRelease = {
  tag_name: 'v2.1.0',
  draft: false,
  published_at: '2026-12-21T10:00:00Z',
  assets: [{ name: 'Shnapp-win-x64.zip', browser_download_url: `${repo}/releases/download/v2.1.0/Shnapp-win-x64.zip` }],
};

test('returns the release with its DMG and checksum URLs', () => {
  const release = parseMacRelease([macRelease('2.1.0')], repo);
  assert.equal(release.version, '2.1.0');
  assert.equal(release.tag, 'macos-v2.1.0');
  assert.equal(release.dmgName, 'Shnapp-macos-2.1.0-arm64.dmg');
  assert.equal(release.dmgUrl, `${repo}/releases/download/macos-v2.1.0/Shnapp-macos-2.1.0-arm64.dmg`);
  assert.equal(release.checksumUrl, `${release.dmgUrl}.sha256`);
  assert.equal(release.releaseUrl, `${repo}/releases/tag/macos-v2.1.0`);
});

test('picks the highest version, comparing numbers rather than text', () => {
  const release = parseMacRelease([macRelease('2.9.0'), macRelease('2.10.0'), macRelease('1.0.0')], repo);
  assert.equal(release.version, '2.10.0');
});

test('ignores Windows releases, drafts, and other tag families', () => {
  assert.equal(parseMacRelease([windowsRelease], repo), null);
  assert.equal(parseMacRelease([macRelease('2.1.0', { draft: true })], repo), null);
  const other = macRelease('3.0.0', { tag_name: 'macos-v3.0.0-beta' });
  assert.equal(parseMacRelease([other], repo), null);
});

test('rejects a release whose files point somewhere else', () => {
  const release = macRelease('2.1.0');
  release.assets[0].browser_download_url = 'https://example.com/Shnapp-macos-2.1.0-arm64.dmg';
  assert.equal(parseMacRelease([release], repo), null);
});

test('requires the checksum file alongside the DMG', () => {
  const release = macRelease('2.1.0');
  release.assets = release.assets.slice(0, 1);
  assert.equal(parseMacRelease([release], repo), null);
});

test('rejects a DMG whose name does not match the tag version', () => {
  const release = macRelease('2.1.0');
  release.tag_name = 'macos-v2.2.0';
  assert.equal(parseMacRelease([release], repo), null);
});

test('returns null for anything that is not a list of releases', () => {
  assert.equal(parseMacRelease(null, repo), null);
  assert.equal(parseMacRelease({ tag_name: 'macos-v2.1.0' }, repo), null);
  assert.equal(parseMacRelease([], repo), null);
});
