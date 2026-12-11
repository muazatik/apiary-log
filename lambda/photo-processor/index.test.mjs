import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseImage, signBody } from './lib.mjs';
import { sign } from '../../api/src/webhook.js';

test('parses PNG dimensions', () => {
  const b = Buffer.alloc(33);
  Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]).copy(b);
  b.writeUInt32BE(800, 16);
  b.writeUInt32BE(600, 20);
  assert.deepEqual(parseImage(b), { type: 'image/png', width: 800, height: 600 });
});

test('parses JPEG dimensions (skipping an APP0 segment)', () => {
  const b = Buffer.from([
    0xff, 0xd8, 0xff, 0xe0, 0x00, 0x04, 0x00, 0x00, // SOI + APP0 (len 4)
    0xff, 0xc0, 0x00, 0x11, 0x08, 0x01, 0xe0, 0x02, 0x80, 0x03, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // SOF0 480x640
  ]);
  assert.deepEqual(parseImage(b), { type: 'image/jpeg', height: 480, width: 640 });
});

test('rejects non-images', () => {
  assert.equal(parseImage(Buffer.from('<?php echo 1; ?>')), null);
});

test('signature matches the API implementation', () => {
  assert.equal(signBody('s', '123', '{"a":1}'), sign('s', '123', '{"a":1}'));
});
