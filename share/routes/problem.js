import { Plain } from "../plain.js";

/** Something that can't be done with a route, in words for the person who looks at it. What `code` can be is in README.md. */
export class Problem extends Plain {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}
