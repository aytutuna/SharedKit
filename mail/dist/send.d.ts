import { type Address } from "./address.ts";
export type Message = {
    from: Address;
    to: Address | Address[];
    replyTo?: Address;
    subject: string;
    text: string;
    html?: string;
    headers?: Record<string, string>;
    idempotencyKey?: string;
};
export type Options = {
    apiKey: string | undefined;
    baseUrl?: string;
    fetch?: typeof fetch;
    timeoutMs?: number;
    maxAttempts?: number;
    sleep?: (ms: number) => Promise<void>;
};
export type SendResult = {
    status: "sent";
    id: string | null;
    duplicate?: true;
} | {
    status: "rejected";
    reason: string;
    httpStatus?: number;
    code?: string;
} | {
    status: "unavailable";
    reason: string;
    httpStatus?: number;
    retryAfter?: number;
};
export declare function send(m: Message, o: Options): Promise<SendResult>;
