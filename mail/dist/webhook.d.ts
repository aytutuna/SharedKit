export type WebhookHeaders = {
    id?: string | null;
    timestamp?: string | null;
    signature?: string | null;
} | {
    get(name: string): string | null | undefined;
};
export type WebhookOptions = {
    now?: number;
    toleranceMs?: number;
};
export declare function verifyWebhook(body: string, headers: WebhookHeaders, secret: string | null | undefined, o?: WebhookOptions): Promise<boolean>;
