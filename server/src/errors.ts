import type { Response } from "express";
import { errorCodes, type Retry } from "./contracts.js";

/** An error with a code from contracts/errors.json. The HTTP status and user message come from the contract. */
export class AppError extends Error {
  readonly code: string;
  readonly http: number;
  readonly retry: Retry;
  /** Machine-readable detail sent to the app (never values or personal data), e.g. ["identical"]. */
  readonly details?: string[];
  constructor(code: string, detail?: string, details?: string[]) {
    const spec = errorCodes[code];
    if (!spec) throw new Error(`unknown error code ${code} (add it to contracts/errors.json first)`);
    super(detail ?? code);
    this.code = code;
    this.http = spec.http || 500;
    this.retry = spec.retry;
    this.details = details;
  }
}

/** Write the contract's error shape: {error: {code, message, retry, request_id}}. */
export function sendError(res: Response, err: unknown, requestId: string): void {
  const e = err instanceof AppError ? err : new AppError("SERVER_ERROR");
  res.status(e.http).json({
    error: {
      code: e.code, message: errorCodes[e.code].user_message, retry: e.retry, request_id: requestId,
      ...(e.details ? { details: e.details } : {}),
    },
  });
}
