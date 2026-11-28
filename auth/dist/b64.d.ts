export declare const toBase64Url: (b: Uint8Array) => string;
export declare function fromBase64Url(s: string): Uint8Array;
export declare const sha256: (text: string) => Promise<string>;
