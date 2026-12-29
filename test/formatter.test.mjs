import test from 'node:test';
import assert from 'node:assert/strict';
import { splitLoraReply } from '../src/formatter.mjs';
import { parseCommandMessage } from '../src/parser.mjs';
import { parseNodeId, formatNodeIdHex } from '../src/config.mjs';

test('parseCommandMessage parses TOTP commands, slash commands, and OK/NO confirmations', () => {
  assert.deepEqual(parseCommandMessage('482910 /app restart jellyfin'), {
    kind: 'command',
    totp: '482910',
    verb: 'app',
    args: ['restart', 'jellyfin'],
    argText: 'restart jellyfin',
    raw: '482910 /app restart jellyfin',
  });
  assert.deepEqual(parseCommandMessage('OK 7319 9988'), {
    kind: 'confirm',
    nonce: '7319',
    credential: '9988',
    raw: 'OK 7319 9988',
  });
  assert.deepEqual(parseCommandMessage('no 7319'), {
    kind: 'cancel',
    nonce: '7319',
    credential: '',
    raw: 'no 7319',
  });
});

test('splitLoraReply strictly enforces UTF-8 byte ceiling and maxChunks', () => {
  const longText = 'MODC status: ' + Array.from({ length: 40 }, (_, i) => `app${i}(running)`).join(' ');
  const chunks = splitLoraReply(longText, 154, 2);
  assert.equal(chunks.length, 2);
  for (const c of chunks) {
    assert.ok(Buffer.byteLength(c, 'utf8') <= 154, `chunk exceeded 154 bytes: ${Buffer.byteLength(c, 'utf8')}`);
  }
  assert.ok(chunks[1].endsWith('...'));
});

test('parseNodeId handles hex !nodeId, 0x, and uint32', () => {
  assert.equal(parseNodeId('!20edcf8f'), 0x20edcf8f);
  assert.equal(parseNodeId('0x20edcf8f'), 0x20edcf8f);
  assert.equal(parseNodeId(552456079), 0x20edcf8f);
  assert.equal(formatNodeIdHex(552456079), '!20edcf8f');
  assert.equal(parseNodeId('invalid'), null);
});
