export const hour = 60 * 60 * 1000;
export const day = hour * 24;
export const beijingDay = now => Math.floor((now + 8*hour)/day)*day - 8*hour;
export const downloadStart = now => beijingDay(now) - 89*day;
export const bytes = new TextEncoder();
export class Problem extends Error {
  constructor(status, message) {super(message); this.status = status;}
}
export function check(ok, status = 400, message = '请求有误，请重试。') {
  if (!ok) throw new Problem(status, message);
}
export function base64(data) {
  return btoa(String.fromCharCode(...new Uint8Array(data)));
}
export function unbase64(text) {
  return Uint8Array.from(atob(text.replaceAll('-', '+').replaceAll('_', '/')), c => c.charCodeAt(0));
}
export function url64(data) {
  return base64(data).replaceAll('+','-').replaceAll('/','_').replaceAll('=','');
}
export function random(n = 24) {
  return url64(crypto.getRandomValues(new Uint8Array(n)));
}
export function readerName() {
  // A display name only. Accounts are always identified by their full random IDs.
  return '读者 ' + String(crypto.getRandomValues(new Uint32Array(1))[0] % 100000).padStart(5,'0');
}
export async function digest(text) {
  return url64(await crypto.subtle.digest('SHA-256', bytes.encode(text)));
}
export function json(value, status = 200, cookie) {
  const headers = new Headers({
    'Content-Type':'application/json; charset=utf-8',
    'Cache-Control':'private, no-store',
    'X-Content-Type-Options':'nosniff',
    'Cross-Origin-Resource-Policy':'same-origin',
    'Content-Security-Policy':"default-src 'none'; frame-ancestors 'none'",
    'Referrer-Policy':'no-referrer'
  });
  if (cookie) headers.set('Set-Cookie', cookie);
  return new Response(JSON.stringify(value), {status, headers});
}
export const isLocal = url => ['localhost','127.0.0.1','[::1]'].includes(url.hostname);
export function cookie(name, value, ttl, local = false, sameSite = 'Lax') {
  return (local ? '' : '__Host-') + 'folio_' + name + '=' + value +
    '; Path=/; HttpOnly; SameSite=' + sameSite + '; Max-Age=' + ttl + (local ? '' : '; Secure');
}
export function readCookie(request, name, local) {
  const start = (local ? '' : '__Host-') + 'folio_' + name + '=';
  const match = (request.headers.get('cookie') || '').split(';').map(x => x.trim()).find(x => x.startsWith(start));
  return match ? match.slice(start.length) : '';
}
export async function readText(request, max = 32768) {
  check(Number(request.headers.get('content-length') || 0) <= max, 413, '内容过长。');
  if (!request.body) return '';
  const reader = request.body.getReader();
  const decoder = new TextDecoder();
  let out = '', length = 0;
  while (true) {
    const {done, value} = await reader.read();
    if (done) break;
    length += value.length;
    if (length > max) {
      await reader.cancel();
      throw new Problem(413, '内容过长。');
    }
    out += decoder.decode(value,{stream:true});
  }
  return out + decoder.decode();
}
export const text = (value, max, label, required = false) => {
  check(typeof value === 'string' && value.length <= max && !/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/u.test(value)
    && (!required || value.trim().length > 0), 400, label + '格式或长度不符合要求。');
  return value.trim();
};

export function addTerm(from, term) {
  check(term === 'month' || term === 'year');
  // Keep the purchase's local time in China and clamp dates such as Jan 31.
  const shift = 8 * hour;
  const date = new Date(from + shift);
  const dayOfMonth = date.getUTCDate();
  date.setUTCDate(1);
  date.setUTCMonth(date.getUTCMonth() + (term === 'year' ? 12 : 1));
  const last = new Date(Date.UTC(date.getUTCFullYear(),date.getUTCMonth() + 1,0)).getUTCDate();
  date.setUTCDate(Math.min(last,dayOfMonth));
  return date.getTime() - shift;
}
