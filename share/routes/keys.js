/**
 * The public keys whose signature phones accept for a published route, by their name. The same ones are in `SigningKey.forRoutes` in
 * LibraryInApp.swift. `pnpm routes:key` has made the first; its private part is only in the keychain of the owner's Mac (README.md).
 *
 * @type {Record<string, string>} The 32 bytes of an Ed25519 key, in base64.
 */
export const ROUTE_KEYS = { "routes-1": "KUKGADd45pYIoIQyE1BL/WqHCa44QgjuhUWEH4Fb+9I=" };
