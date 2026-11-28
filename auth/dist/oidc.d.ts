export type Provider = "apple" | "google";
export type PublishedKey = JsonWebKey & {
    kid?: string;
};
export interface KeySource {
    get(provider: Provider, kid: string): Promise<PublishedKey | undefined>;
}
export declare class IdentityRejectedError extends Error {
    name: string;
}
export declare class KeysUnavailableError extends Error {
    name: string;
}
export declare class ProviderNotConfiguredError extends Error {
    name: string;
}
export interface Identity {
    provider: Provider;
    sub: string;
    email?: string;
    exp: number;
}
export declare function verifyIdToken(provider: Provider, token: string, nonce: string, audiences: string | undefined, keys: KeySource, now?: number): Promise<Identity>;
