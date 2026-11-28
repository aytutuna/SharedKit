export declare const MINUTE = 60000;
export declare const DAY = 86400000;
export declare function checkBrand(name: string): string;
export declare const bytes: (s: string) => Uint8Array<ArrayBuffer>;
export declare function hmac(key: string, text: string): Promise<string>;
export declare const randomId: () => string;
export declare function randomDigits(): string;
export interface Window {
    count: number;
    since: number;
}
export declare const emptyWindow: () => Window;
export declare const windowFull: (w: Window, now: number, ms: number, limit: number) => boolean;
export declare function windowAdd(w: Window, now: number, ms: number): void;
export declare const windowIdle: (w: Window, now: number, ms: number) => boolean;
export declare class CallerCounts {
    private ms;
    private max;
    private by;
    constructor(ms: number, max?: number);
    full(caller: string, now: number, limit: number): boolean;
    add(caller: string, now: number): void;
    forgive(caller: string): void;
    prune(now: number): void;
}
