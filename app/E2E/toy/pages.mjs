// Stands in for a test with Playwright: a browser without a window, over a
// pipe. Its page counts, and writes down what is done to it; or it takes a
// few steps, of which one may go wrong.
import { spawn } from 'node:child_process'
import { appendFileSync, mkdtempSync } from 'node:fs'
import { createServer } from 'node:http'
import { fileURLToPath } from 'node:url'

const [browser, folder, mode = 'counts'] = process.argv.slice(2)
const style = 'margin:0;font:700 160px system-ui;display:grid;place-items:center;height:100vh'
const counts = `<body style="${style};background:#dff">
<p id=n>0</p><script>
setInterval(() => { n.textContent++ }, 100)
const tell = (kind, more) => fetch('/told', { method: 'POST', body: JSON.stringify({ kind, ...more }) })
onclick = e => tell('click', { x: e.clientX / innerWidth, y: e.clientY / innerHeight })
onkeydown = e => tell('key', { key: e.key })
</script>`
const steps = `<body style="${style};background:#eee"><p id=n>Cart</p><script>
const all = ['Cart', 'Address', '${mode === 'broken' ? 'Error' : 'Pay'}', '${mode === 'broken' ? 'Error' : 'Done'}']
let i = 0
setInterval(() => { n.textContent = all[i = Math.min(i + 1, 3)] }, 900)
</script>`

if (browser === '--serve') {
  createServer((request, response) => {
    if (request.method !== 'POST') return response.end(mode === 'counts' ? counts : steps)
    request.on('data', d => appendFileSync(folder + '/told.jsonl', d + '\n')).on('end', () => response.end())
  }).listen(0, '127.0.0.1', function () { console.log(this.address().port) })
} else {
  // Beside the test, as a project's own server is.
  const server = spawn(process.execPath, [fileURLToPath(import.meta.url), '--serve', folder, mode], { stdio: ['ignore', 'pipe', 'inherit'] })
  server.stdout.once('data', port => {
    const child = spawn(
      browser,
      [
        '--headless', '--no-first-run', '--window-size=1280,720', '--user-data-dir=' + mkdtempSync(folder + '/profile-'),
        '--remote-debugging-pipe', `http://127.0.0.1:${`${port}`.trim()}/`,
      ],
      { stdio: ['ignore', 'ignore', 'ignore', 'pipe', 'pipe'] },
    )
    const stop = code => { child.kill('SIGKILL'); server.kill(); process.exit(code) }
    process.on('SIGTERM', () => stop(0))
    if (mode === 'broken') setTimeout(() => console.log('Error: expected "Pay"\n    at steps (pages.mjs:21:9)'), 3500)
    setTimeout(() => stop(mode === 'broken' ? 1 : 0), mode === 'counts' ? 10000 : 5500)
  })
}
