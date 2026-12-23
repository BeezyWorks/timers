/** Shown when an invite link opens in a browser instead of the app. `code` is already checked to be letters and digits. */
export function joinPage(code: string): Response {
  const shown = code.match(/.{4}/g)!.join('-')
  return new Response(
    `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<meta name="robots" content="noindex"><title>Join a household in All the Timers</title>
<style>:root{color-scheme:light dark}body{font:17px/1.5 system-ui;max-width:26rem;margin:18vh auto;padding:0 1.5rem;text-align:center}
a{display:inline-block;margin:1rem 0;padding:.8rem 1.6rem;border-radius:99px;background:#e8730c;color:#fff;font-weight:600;text-decoration:none}
code{font-size:1.2rem;letter-spacing:.05em}</style>
<h1>Join a household</h1><p>Open this on a phone that has All the Timers.</p>
<a href="baderechtimers://join/${code}">Open in All the Timers</a><p>Or type this code in the app:<br><code>${shown}</code></p></html>`,
    {
      headers: {
        'content-type': 'text/html; charset=utf-8',
        'cache-control': 'no-store',
        'referrer-policy': 'no-referrer',
        'content-security-policy': "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'",
      },
    },
  )
}
