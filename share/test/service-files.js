/** What the Worker is made of. The runtime of the tests has to be told. */
export const MODULES = [
  "worker.js", "hike.js", "plain.js", "request.js",
  ...["answer", "apple", "gone", "keys", "list", "problem", "review", "route", "service", "sign"].map((name) => `routes/${name}.js`),
  ...["form", "gone", "held", "photo", "picture", "service", "standing", "timer"].map((name) => `photos/${name}.js`),
];
