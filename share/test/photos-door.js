// Only for the tests: a way in to the Worker that checks photos, which has none itself. It puts a pretended model in place of the one
// at Cloudflare, as that one can't run on this computer. Claude is asked through its real SDK, and the test answers instead.
import Photos, { Spending } from "./worker.js";

export { Spending };

export default {
  async fetch(request, env, ctx) {
    const { settings = {}, refusals, month } = JSON.parse(request.headers.get("X-Test"));
    const counter = env.SPENDING.get(env.SPENDING.idFromName("all"));
    // [what to call, with what]
    if (month) return Response.json((await counter[month[0]](...month.slice(1))) ?? null);
    const AI = {
      run: async (model, input) => {
        const answer = await env.CLOUDFLARE.fetch("http://ai/", { method: "POST", body: JSON.stringify({ model, input }) });
        if (!answer.ok) throw new Error("Capacity temporarily exceeded");
        return answer.json();
      },
    };
    const photos = new Photos(ctx, { ...env, ...settings, AI });
    if (request.method === "GET") return photos.fetch(request);
    return Response.json(await photos.check(await request.arrayBuffer(), refusals));
  },
};
