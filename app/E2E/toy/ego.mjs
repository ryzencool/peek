#!/usr/bin/env node
// Stands in for ego lite's command: runs the script it is given with an `ego`
// whose task spaces are those in ego.json, and whose pages are two pictures
// that take turns. What is asked of it goes to told.jsonl.
import { appendFileSync, readFileSync, writeFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

const folder = process.env.PEEK_DIR + '/'
const spaces = () => JSON.parse(readFileSync(folder + 'ego.json', 'utf8'))
const pictures = [0, 1].map(i => readFileSync(folder + i + '.jpg').toString('base64'))
const casts = new Map()
let sessions = 0

const answer = m => setImmediate(() => ego.onCDPMessage?.(JSON.stringify(m)))
const film = sessionId => {
  const cast = { n: 0, open: 0 }
  cast.timer = setInterval(() => {
    if (cast.open > 2) return
    cast.open++
    answer({
      sessionId, method: 'Page.screencastFrame',
      params: { sessionId: ++cast.n, data: pictures[cast.n % 2], metadata: { deviceWidth: 1458, deviceHeight: 770 } },
    })
  }, 100)
  return cast
}

globalThis.ego = {
  listTaskSpaces: async () => ({ taskSpaces: spaces() }),
  listTabs: async id => {
    const space = spaces().find(s => s.id === id)
    appendFileSync(folder + 'told.jsonl', JSON.stringify({ space: id }) + '\n')
    return space?.ownership === 'agent'
      ? { tabs: [{ targetId: id + '-other', active: false }, { targetId: `${id}-${space.tab}`, active: true }] } : { error: 'no' }
  },
  sendCDPMessage(id, text) {
    if (spaces().find(s => s.id === id)?.ownership !== 'agent') return ego.onSendCDPMessageError?.('no', 'EGO_TASK_SPACE_USER_IN_CONTROL')
    const m = JSON.parse(text)
    appendFileSync(folder + 'told.jsonl', JSON.stringify({ space: id, ...m }) + '\n')
    let result = {}
    if (m.method === 'Target.attachToTarget') result = { sessionId: 's' + ++sessions }
    if (m.method === 'Page.startScreencast') casts.set(m.sessionId, film(m.sessionId))
    if (m.method === 'Page.screencastFrameAck' && casts.has(m.sessionId)) casts.get(m.sessionId).open--
    if (m.method === 'Page.stopScreencast') { clearInterval(casts.get(m.sessionId)?.timer); casts.delete(m.sessionId) }
    answer({ id: m.id, result, sessionId: m.sessionId })
  },
}

const [, , command, flag, script] = process.argv
if (command !== 'nodejs' || flag !== '-e') process.exit(64)
writeFileSync(folder + 'ego.pid', String(process.pid))
const file = folder + 'script.mjs'
writeFileSync(file, script)
await import(pathToFileURL(file).href)
process.exit(0)
