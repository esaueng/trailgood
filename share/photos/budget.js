// The limit for what the checks may cost in a month. One counter for all of them, so that two photos at once can't both get the
// last cent. It keeps one number for this month, and nothing about any photo.
import { DurableObject } from "cloudflare:workers";

/** Months end at midnight in Greenwich, like on the bills. */
const monthOf = (time) => new Date(time).toISOString().slice(0, 7);

export class Spending extends DurableObject {
  constructor(state, env) {
    super(state, env);
    state.storage.sql.exec("CREATE TABLE IF NOT EXISTS spent (month TEXT PRIMARY KEY, sum INTEGER NOT NULL)");
  }

  /** Sets aside the most that one photo can cost, before the model is asked. Gives the month, or null when it would be too much. */
  reserve(most, limit, now = Date.now()) {
    if (!Number.isSafeInteger(most) || most < 0 || !Number.isSafeInteger(limit)) return null;
    const month = monthOf(now);
    if (this.spent(now) + most > limit) return null;
    const { sql } = this.ctx.storage;
    sql.exec("DELETE FROM spent WHERE month <> ?", month);
    sql.exec("INSERT INTO spent VALUES (?, ?) ON CONFLICT (month) DO UPDATE SET sum = sum + excluded.sum", month, most);
    return month;
  }

  /** Puts what it did cost in place of what was set aside. */
  settle(month, most, cost) {
    if (!Number.isSafeInteger(cost) || cost < 0) return;
    this.ctx.storage.sql.exec("UPDATE spent SET sum = sum + ? WHERE month = ?", cost - most, month);
  }

  /** Millionths of a dollar. */
  spent(now = Date.now()) {
    return this.ctx.storage.sql.exec("SELECT sum FROM spent WHERE month = ?", monthOf(now)).toArray()[0]?.sum ?? 0;
  }
}
