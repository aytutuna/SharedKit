import type { Store } from "./store.ts";
interface State {
    account?: string;
    used: Record<string, number>;
}
export declare class IdentityCore {
    private store;
    private now;
    private s;
    constructor(store: Store<State>, now?: () => number);
    load(): Promise<void>;
    account(): string | undefined;
    bind(account: string): Promise<void>;
    use(tokenHash: string, exp: number, now?: number): Promise<boolean>;
    claim(account: string): Promise<string>;
    release(account: string): Promise<void>;
    erase(): Promise<void>;
}
export {};
