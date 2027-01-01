/** What the Worker is made of. The runtime of the tests has to be told. */
export const MODULES = ["worker.js", "hike.js", "request.js", ...["apple", "list", "route", "service"].map((name) => `routes/${name}.js`)];
