/**
 * The public keys whose signature phones accept for a published route, by their name. The same ones are in `SigningKey.forRoutes` in
 * LibraryInApp.swift. There is none yet: `pnpm routes:key` makes the first (README.md, "Going live with routes").
 *
 * @type {Record<string, string>} The 32 bytes of an Ed25519 key, in base64.
 */
export const ROUTE_KEYS = {};
