// Loaded into every Node a watched command starts. A browser that Playwright
// starts without a window speaks only to it, over a pipe; asked for a port
// too, it can be watched. (Seen by: app/Sources/PeekKit/Pages.swift.)
const processes = require('node:child_process')
const spawn = processes.spawn
processes.spawn = function (file, args, ...rest) {
  if (
    Array.isArray(args) &&
    args.includes('--remote-debugging-pipe') &&
    args.some(a => /^--headless(=|$)/.test(a)) &&
    !args.some(a => /^--remote-debugging-port(=|$)/.test(a))
  )
    args = ['--remote-debugging-port=0', ...args]
  return spawn.call(this, file, args, ...rest)
}
require('node:module').syncBuiltinESMExports()
