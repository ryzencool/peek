// Stands in for a test with Playwright: a browser without a window, over a
// pipe, on a page that counts, and writes down where it is clicked.
import { spawn } from 'node:child_process'
import { appendFileSync, mkdtempSync } from 'node:fs'
import { createServer } from 'node:http'

const [browser, folder] = process.argv.slice(2)
const page = `<body style="margin:0;font:700 160px system-ui;display:grid;place-items:center;height:100vh;background:#dff">
<p id=n>0</p><script>
setInterval(() => { n.textContent++ }, 100)
const tell = (kind, more) => fetch('/told', { method: 'POST', body: JSON.stringify({ kind, ...more }) })
onclick = e => tell('click', { x: e.clientX / innerWidth, y: e.clientY / innerHeight })
onkeydown = e => tell('key', { key: e.key })
</script>`
const server = createServer((request, response) => {
  if (request.method !== 'POST') return response.end(page)
  request.on('data', d => appendFileSync(folder + '/told.jsonl', d + '\n')).on('end', () => response.end())
}).listen(0, '127.0.0.1', () => {
  const child = spawn(
    browser,
    [
      '--headless', '--no-first-run', '--window-size=1280,720', '--user-data-dir=' + mkdtempSync(folder + '/profile-'),
      '--remote-debugging-pipe', `http://127.0.0.1:${server.address().port}/`,
    ],
    { stdio: ['ignore', 'ignore', 'ignore', 'pipe', 'pipe'] },
  )
  const stop = () => { child.kill('SIGKILL'); process.exit(0) }
  process.on('SIGTERM', stop)
  setTimeout(stop, 10000)
})
