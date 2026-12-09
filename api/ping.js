// Daily keep-alive (Vercel cron): a real query so the free Supabase project isn't paused for inactivity.
const SUPABASE_URL = 'https://lypbillwjaeghfpjrgnt.supabase.co';
const SUPABASE_KEY = 'sb_publishable_E8x3dkAa6ewCg78hkrYT0w_S8K7mvb1';

export async function GET() {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/ping`, {
    method: 'POST',
    headers: { apikey: SUPABASE_KEY, Authorization: `Bearer ${SUPABASE_KEY}`, 'Content-Type': 'application/json' },
    body: '{}',
  });
  return new Response(res.ok ? 'ok' : 'failed', { status: res.ok ? 200 : 502, headers: { 'Cache-Control': 'no-store' } });
}
