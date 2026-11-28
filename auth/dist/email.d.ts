export declare function normalizeEmail(raw: unknown): string | undefined;
export interface Mail {
    to: string;
    subject: string;
    text: string;
}
export interface Mailer {
    send(mail: Mail): Promise<void>;
    ready?(): boolean;
}
export declare class MailNotConfiguredError extends Error {
    name: string;
}
export declare class MailFailedError extends Error {
    name: string;
}
export declare function canonicalEmail(address: string): string;
