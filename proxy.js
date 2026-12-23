// Short links: elfdisco.com/<name> → wherever it points.
// Runs before the static site. Anything that isn't a live short link falls through untouched.
import { next, geolocation, ipAddress } from '@vercel/functions';

const SUPABASE_URL = 'https://lypbillwjaeghfpjrgnt.supabase.co';
const SUPABASE_KEY = 'sb_publishable_E8x3dkAa6ewCg78hkrYT0w_S8K7mvb1'; // publishable: safe in the open

// real top-level folders of the site: never worth a database lookup
const SITE_PATHS = new Set(['giftlist', 'links', 'admin', 'icon-auto', 'api']);
const SLUG = /^\/([A-Za-z0-9-]{1,64})\/?$/;

// preview and local hosts behave like the main domain
function shortHost(host) {
  host = (host || '').toLowerCase().replace(/:\d+$/, '').replace(/^www\./, '');
  if (!host || host === 'localhost' || host.endsWith('.vercel.app')) return 'elfdisco.com';
  return host;
}

export default async function proxy(request) {
  const url = new URL(request.url);
  const m = url.pathname.match(SLUG);
  if (!m || SITE_PATHS.has(m[1].toLowerCase())) return next();

  let row;
  try {
    const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/shortlink_resolve`, {
      method: 'POST',
      headers: { apikey: SUPABASE_KEY, Authorization: `Bearer ${SUPABASE_KEY}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        p_host: shortHost(request.headers.get('host')),
        p_slug: m[1].toLowerCase(),
        p_ip: ipAddress(request) || null,
        p_user_agent: request.headers.get('user-agent'),
        p_referrer: request.headers.get('referer'),
        p_country: geolocation(request).country || null,
      }),
      signal: AbortSignal.timeout(4000),
    });
    if (res.ok) [row] = await res.json();
    else console.error('shortlink_resolve', res.status, await res.text());
  } catch (e) {
    console.error('shortlink_resolve failed', e);
  }
  if (!row) return next();

  return new Response(null, {
    status: row.redirect_code || 302,
    headers: {
      Location: row.destination,
      'Cache-Control': row.redirect_code === 301 || row.redirect_code === 308 ? 'public, max-age=3600' : 'private, no-store',
    },
  });
}
