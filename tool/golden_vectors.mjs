// Prints the golden byte vectors used by packages/qvac/test/wire_test.dart,
// encoded by Holepunch's own JS libraries. Run with a runtime's node_modules:
//
//   NODE_PATH=~/.qvac_flutter/runtime/node_modules node tool/golden_vectors.mjs
import { createRequire } from 'node:module'
import path from 'node:path'

const require = createRequire(path.join(process.env.NODE_PATH ?? '.', 'x.js'))
const c = require('compact-encoding')
const m = require(path.join(process.env.NODE_PATH ?? 'node_modules', 'bare-rpc/lib/messages.js'))

const enc = (msg) => Buffer.concat([c.encode(m.header, msg), msg.data ? Buffer.from(msg.data) : Buffer.alloc(0)]).toString('hex')
const err = { message: 'boom', code: 'E_X', errno: -5 }
const frames = {
  request: enc({ type: 1, id: 1, command: 0, stream: 0, data: Buffer.from('{"type":"heartbeat"}') }),
  request_big_id: enc({ type: 1, id: 300, command: 0, stream: 0, data: Buffer.from('x') }),
  response: enc({ type: 2, id: 1, stream: 0, error: null, data: Buffer.from('ok') }),
  error_response: enc({ type: 2, id: 7, stream: 0, error: err, data: null }),
  response_open: enc({ type: 2, id: 2, stream: 1, error: null, data: null }),
  stream_open: enc({ type: 3, id: 2, stream: 0x201, error: null, data: null }),
  stream_data: enc({ type: 3, id: 2, stream: 0x210, error: null, data: Buffer.from('chunk\n') }),
  stream_end: enc({ type: 3, id: 2, stream: 0x220, error: null, data: null }),
  stream_close_error: enc({ type: 3, id: 2, stream: 0x282, error: err, data: null }),
  stream_destroy: enc({ type: 3, id: 2, stream: 0x240, error: null, data: null }),
  cancel: enc({ type: 4, id: 3, error: err, data: null })
}
const uint = Object.fromEntries([0, 1, 0xfc, 0xfd, 0xffff, 0x10000, 0xffffffff, 0x100000000].map((n) => [n, c.encode(c.uint, n).toString('hex')]))
const int = Object.fromEntries([0, -1, 1, -5, 1000, -1000].map((n) => [n, c.encode(c.int, n).toString('hex')]))
console.log(JSON.stringify({ frames, uint, int, utf8: c.encode(c.utf8, 'héllo').toString('hex') }, null, 1))
