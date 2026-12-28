// Only for the tests: a way in to the Worker that checks photos, which has none itself. What it sends to OpenRouter ends in the test.
import Photos, { Spending } from "./worker.js";

export { Spending };

export default {
  async fetch(request, env, ctx) {
    const { settings = {}, again, month } = JSON.parse(request.headers.get("X-Test"));
    const counter = env.SPENDING.get(env.SPENDING.idFromName("all"));
    // [what to call, with what]
    if (month) return Response.json((await counter[month[0]](...month.slice(1))) ?? null);
    const photos = new Photos(ctx, { ...env, ...settings });
    if (request.method === "GET") return photos.fetch(request);
    const { photo, ...answer } = await photos.check(await request.arrayBuffer(), again);
    return Response.json({ ...answer, ...(photo && { photo: photo.toBase64() }) });
  },
};
