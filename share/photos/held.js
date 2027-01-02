// What happens with a photo that may be the worst there is: a child and nudity can both not be ruled out, or a model refused to look at it. Only this
// file knows how holding works, and nothing else may (../README.md, "What is held"). It puts them away, and says how many there are. Nothing shows,
// opens or deletes one.
//
// Each has a folder: v1/<ID>-<SHA-256 of the picture as it came>/, with came.jpg, drawn.jpg and about.json. Whoever reads about.json ignores the
// fields that they don't know, so others can be added.

const hash = async (bytes) => Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)), (byte) => byte.toString(16).padStart(2, "0")).join("");

/**
 * Puts a photo away, with everything that a report would need. Done twice, it is there once. What isn't known any more is left out: better that than
 * not at all.
 *
 * @param storage The one for held photos.
 * @param {{ id: string, account?: string, trail?: string, at?: number[], month?: string, asked?: number, arrived?: Date, because?: object }} photo
 * `because` has the answers of the form that led to this, or how often a model refused to look.
 * @param {{ came?: Uint8Array, drawn?: Uint8Array }} pictures As it came, and as it was drawn anew.
 */
export async function hold(storage, { id, account, trail, at, month, asked, sha256, arrived, because }, { came, drawn }) {
  const folder = `v1/${id}-${sha256 ?? (came ? await hash(came) : "unknown")}`;
  // The storage may be locked, and then it takes nothing where something is, whatever the condition. So look first.
  const put = async (name, what) => {
    if (!(await storage.head(`${folder}/${name}`))) await storage.put(`${folder}/${name}`, what, { onlyIf: new Headers({ "If-None-Match": "*" }) });
  };
  const files = {};
  for (const [name, bytes] of Object.entries({ came, drawn })) {
    if (!bytes) continue;
    await put(`${name}.jpg`, bytes);
    files[`${name}.jpg`] = { sha256: await hash(bytes), bytes: bytes.length };
  }
  // Last, so where this is, all is there.
  await put("about.json", JSON.stringify({ format: 1, id, account, trail, at, month, asked, arrived, held: new Date(), because, files }));
}

/** How many are held. */
export async function held(storage) {
  const folders = new Set();
  for (let cursor; ; ) {
    const page = await storage.list({ prefix: "v1/", ...(cursor && { cursor }) });
    for (const { key } of page.objects) folders.add(key.split("/")[1]);
    if (!page.truncated) return folders.size;
    if (page.cursor === cursor) throw new Error("The list of the storage doesn't end");
    cursor = page.cursor;
  }
}
