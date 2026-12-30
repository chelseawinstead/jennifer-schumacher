// Link previews for Jennifer's Big 5-0. Messaging apps read the page's tags without running its scripts, so the
// photo and blurb Jennifer sets on her team page are written into the tags here. People always get the plain page,
// and if anything goes wrong so do the messaging apps.
export const config = { matcher: ['/big-50', '/big-50/party'] };

const INFO = 'https://agnpwmdwofrdyqzttmlv.supabase.co/functions/v1/big-50?action=info';
const BOT = /bot|facebookexternalhit|facebot|whatsapp|telegram|slack|discord|skype|linkedin|pinterest|snapchat|viber|line\/|preview|crawler|spider|embed|curl/i;
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

// carry on to the plain page, noting why (x-share-preview header) so a problem is easy to spot
const plain = (why) => new Response(null, { headers: { 'x-middleware-next': '1', 'x-share-preview': why } });

export default async function middleware(req) {
  if (req.method !== 'GET' || req.headers.get('x-share-inner')) return;
  const person = req.headers.get('sec-fetch-mode') === 'navigate' && !BOT.test(req.headers.get('user-agent') || '');
  if (person) return;
  try {
    const url = new URL(req.url);
    const headers = { 'x-share-inner': '1' };
    for (const k of ['cookie', 'x-vercel-protection-bypass']) if (req.headers.get(k)) headers[k] = req.headers.get(k);
    const [page, info] = await Promise.all([
      fetch(url.origin + url.pathname, { headers, redirect: 'manual', signal: AbortSignal.timeout(4000) }),
      fetch(INFO, { cache: 'no-store', signal: AbortSignal.timeout(4000) }).then((r) => r.json()),
    ]);
    if (page.status !== 200 || !info.ok) return plain('page ' + page.status + ', info ' + !!info.ok);
    const { share_photo: photo, share_text: text } = info.party;
    let html = await page.text();
    const put = (keys, value) => {
      html = html.replace(new RegExp('(<meta (?:name|property)="(?:' + keys + ')" content=")[^"]*(")', 'g'), (_m, a, b) => a + esc(value) + b);
    };
    if (text) put('description|og:description|twitter:description', text);
    if (photo) { put('og:image|twitter:image', photo); put('og:image:alt', "Jennifer's Big 5-0"); }
    return new Response(html, { headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store', 'x-robots-tag': 'noindex', 'x-share-preview': 'team page' } });
  } catch (e) {
    return plain(String((e && e.name) || 'error'));
  }
}
