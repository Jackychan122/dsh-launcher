#!/usr/bin/env node
// A test double for `dsh web` (the @deepseek-ai/dsh CLI). It speaks the part of the protocol the
// launcher relies on, in any of three generations of the real server, chosen with MOCK_DSH_STYLE:
//
//   modern (default)   node bin.js web --no-open --port <port>
//                      dsh web: http://127.0.0.1:<port>/?token=<token>     once it listens
//                      GET /?token=X  303 to ./ and a session cookie
//                      GET /          the page for a request that carries the cookie, 401 for any other
//
//   legacy             the 0.1.0 generation: no --no-open (it is a usage error), no token, and the
//                      LAN address after the URL:
//                      dsh web: http://127.0.0.1:<port> (LAN: http://192.0.2.10:<port>)
//                      GET /          the page, for anyone
//
//   entries            from 0.2.3 on: like modern, and after the URL one line per other entry point:
//                      dsh web: http://127.0.0.1:<port>/?token=<token>
//                      dsh other: http://127.0.0.1:<port>/other/?token=<another token>
//
//   dying              a release that cannot boot (its plugin tree fails to load): it prints its URL
//                      and dies a moment later without ever listening:
//                      dsh web: http://127.0.0.1:<port>
//                      Error: dsh: plugin tree failed to load: ...
//
// MOCK_DSH_BOOT_MS slows the start-up down, the way the real server takes a while to boot.
// MOCK_DSH_LISTEN_DELAY_MS has the URL printed that long before the port actually listens, as
// releases of the 0.1.0 generation did.
'use strict';

const http = require('node:http');
const crypto = require('node:crypto');

function argument(name, fallback) {
  const index = process.argv.indexOf(name);
  return index >= 0 && process.argv[index + 1] ? process.argv[index + 1] : fallback;
}
function fail(message) {
  process.stderr.write('error: ' + message + '\n');
  process.exit(1);
}

const style = process.env.MOCK_DSH_STYLE || 'modern';
if (!['modern', 'legacy', 'entries', 'dying'].includes(style)) fail(`MOCK_DSH_STYLE "${style}" is not one of modern, legacy, entries, dying`);

const args = process.argv.slice(2);
if (args[0] !== 'web') fail(`unknown command "${args[0] || ''}"`);
if (args.includes('-h') || args.includes('--help')) {
  process.stdout.write([
    'Usage: dsh --profile web [options]',
    '',
    'Serve the DeepSeek Harness browser UI.',
    '',
    'Options:',
    ...(style === 'legacy' ? [] : ['  --no-open                      do not open the Web UI in the default browser']),
    '  --port <port>                  listen port',
    '  -h, --help                     show this help',
    '',
  ].join('\n'));
  process.exit(0);
}
for (const arg of args) {
  if (arg.startsWith('-') && !['--port', '--no-open', '--open'].includes(arg)) fail(`unknown option '${arg}'`);
}
if (style === 'legacy' && args.includes('--no-open')) fail(`unknown option '--no-open'`);

const port = Number(argument('--port', '3080'));
const bootMs = Number(process.env.MOCK_DSH_BOOT_MS || '1500');
const listenDelayMs = Number(process.env.MOCK_DSH_LISTEN_DELAY_MS || '0');
const title = process.env.MOCK_DSH_TITLE || 'Launcher test \u00b7 DeepSeek Harness';
const legacy = style === 'legacy';
const token = legacy ? '' : crypto.randomBytes(24).toString('base64url');
const sideToken = legacy ? '' : crypto.randomBytes(24).toString('base64url');
const cookie = 'dsh_launcher_test=' + crypto.randomBytes(16).toString('base64url');
const root = `http://127.0.0.1:${port}`;
const page = `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>${title}</title>
  <style>
    body { margin: 0; min-height: 100vh; display: grid; place-items: center; background: #f4f6fb;
           color: #202428; font: 16px/1.5 "Segoe UI", system-ui, sans-serif; }
    code { background: #e6eaf3; padding: 2px 6px; border-radius: 4px; }
  </style>
</head>
<body>
  <p>This window is served by the <code>dsh</code> test double of DSH Launcher's test-suite.</p>
</body>
</html>`;

const server = http.createServer((request, response) => {
  const url = new URL(request.url, root);

  if (!legacy && request.method === 'GET' && url.pathname === '/' && url.searchParams.get('token') === token) {
    response.writeHead(303, {
      location: './',
      'cache-control': 'no-store',
      'referrer-policy': 'no-referrer',
      'set-cookie': `${cookie}; Path=/; HttpOnly; SameSite=Lax`,
    });
    response.end();
    return;
  }

  if (request.method === 'GET' && url.pathname === '/' && (legacy || String(request.headers.cookie || '').includes(cookie))) {
    response.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' });
    response.end(page);
    return;
  }

  response.writeHead(401, { 'content-type': 'text/plain; charset=utf-8' });
  response.end('Unauthorized\n');
});

function announce() {
  const lines = legacy || style === 'dying'
    ? [`dsh web: ${root}${legacy ? ` (LAN: http://192.0.2.10:${port})` : ''}`]
    : [`dsh web: ${root}/?token=${token}`];
  if (style === 'entries') {
    lines.push(`dsh other: ${root}/other/?token=${sideToken}`);
    lines.push('dsh web: opening nothing; pass --no-open to disable');
  }
  process.stdout.write(lines.join('\n') + '\n');
}

setTimeout(() => {
  announce();
  if (style === 'dying') {
    // what a release with a broken plugin tree does: it has printed its URL, then it exits
    setTimeout(() => {
      process.stderr.write('\nError: dsh: plugin tree failed to load: dsh: plugin(s) failed to load: @deepseek-ai/example\n');
      process.exit(1);
    }, 400);
    return;
  }
  if (listenDelayMs > 0) setTimeout(listen, listenDelayMs); else listen();
}, bootMs);

function listen() {
  server.listen(port, '127.0.0.1');
}
