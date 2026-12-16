// Sliding-window rate limiter in memory (keys are hashed so no email sits in memory as plain text).
import { createHash } from "node:crypto";
import type { Clock } from "../clock.js";

export class RateLimiter {
  private readonly hits = new Map<string, number[]>();
  private lastPrune = 0;
  /** Above this many keys, idle ones are dropped (at most once per window), so memory stays bounded. */
  static readonly PRUNE_ABOVE = 1000;
  constructor(
    private readonly clock: Clock,
    private readonly limit: number,
    private readonly windowMs: number,
  ) {}

  private key(k: string): string {
    return createHash("sha256").update(k).digest("hex");
  }

  /** Count one hit; false when the limit is already reached in the window (the hit is not counted then). */
  hit(k: string): boolean {
    const now = this.clock.now().getTime();
    this.prune(now);
    const key = this.key(k);
    const list = (this.hits.get(key) ?? []).filter((t) => t > now - this.windowMs);
    if (list.length >= this.limit) {
      this.hits.set(key, list);
      return false;
    }
    list.push(now);
    this.hits.set(key, list);
    return true;
  }

  /** True when the key has reached the limit (without counting). */
  blocked(k: string): boolean {
    const now = this.clock.now().getTime();
    return (this.hits.get(this.key(k)) ?? []).filter((t) => t > now - this.windowMs).length >= this.limit;
  }

  /** Number of keys held (for tests and memory checks). */
  size(): number {
    return this.hits.size;
  }

  private prune(now: number): void {
    if (this.hits.size <= RateLimiter.PRUNE_ABOVE || now - this.lastPrune < this.windowMs) return;
    this.lastPrune = now;
    for (const [key, list] of this.hits) if (!list.some((t) => t > now - this.windowMs)) this.hits.delete(key);
  }

  /** Give back one hit counted by hit() (the newest), e.g. when the attempt could not be judged at all. */
  release(k: string): void {
    const key = this.key(k);
    const list = this.hits.get(key);
    if (!list || list.length === 0) return;
    list.pop();
    if (list.length === 0) this.hits.delete(key);
  }

  reset(k: string): void {
    this.hits.delete(this.key(k));
  }
}
