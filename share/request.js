// Reading what comes and answering, without a word about it anywhere.

/** The body as text. Null when it is larger than `limit`, whatever the request says about that. */
export async function read(request, limit) {
  if (!(Number(request.headers.get("Content-Length") ?? NaN) <= limit) || !request.body) return null;
  const parts = [];
  let size = 0;
  for await (const part of request.body) {
    size += part.byteLength;
    if (size > limit) return null;
    parts.push(part);
  }
  return new TextDecoder("utf-8", { fatal: true }).decode(await new Blob(parts).arrayBuffer());
}

export const say = (status, headers = {}, body = null) =>
  new Response(body, { status, headers: { "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff", ...headers } });
