/** Something went wrong, in words for the person at the page. Any other error is never shown: its text could quote a line. */
export class Plain extends Error {}

/** Nobody can say whether it was done or not. */
export class Unsure extends Plain {}

export const inWords = (error) => (error instanceof Plain ? error.message : "Something went wrong here.");
