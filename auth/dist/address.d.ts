import type { Deps, Store } from "./store.ts";
import { type Window } from "./util.ts";
export type Purpose = "signup" | "signin" | "link" | "emailold" | "setpw" | `email:${string}`;
export type Sent = "sent" | "limited" | "busy" | "not-configured";
interface Code {
    hash: string;
    expires: number;
    tries: number;
    mailTo: string;
    extra?: unknown;
}
export interface AddressState {
    account?: string;
    mailTo?: string;
    sends: number[];
    codes: Partial<Record<Purpose, Code>>;
    password: Window;
    code: Window;
    misses?: number;
}
export type Taken = {
    ok: true;
    account?: string;
    mailTo: string;
    extra?: unknown;
} | {
    ok: false;
};
export declare class AddressCore {
    private store;
    private deps;
    private s;
    private codeCallers;
    private passwordCallers;
    private tried;
    constructor(store: Store<AddressState>, deps: Deps);
    load(): Promise<void>;
    private clock;
    private get brand();
    private save;
    account(): string | undefined;
    private repair;
    private ready;
    private reserveSend;
    private later;
    private hash;
    private issue;
    requestSignup(typed: string, canonical: string, now?: number): Promise<Sent>;
    requestSignin(canonical: string, now?: number): Promise<Sent>;
    requestLink(canonical: string, identity: {
        id: string;
        provider: string;
        app: string;
        device: string;
    }, now?: number): Promise<Sent | "none">;
    requestEmail(typed: string, canonical: string, account: string, now?: number): Promise<Sent>;
    requestOldCheck(canonical: string, account: string, purpose?: "emailold" | "setpw", now?: number, change?: {
        typed: string;
        canonical: string;
    }): Promise<Sent | "none">;
    notifyChange(to: string, kind: "changing" | "changed", other: string): Promise<boolean>;
    takeCode(purpose: Purpose, code: unknown, canonical: string, caller: string, only?: Record<string, string>, now?: number, keep?: boolean): Promise<Taken>;
    dropCode(purpose: Purpose): Promise<void>;
    bindAccount(id: string, mailTo: string): Promise<boolean>;
    unbind(id: string): Promise<void>;
    passwordTry(caller: string, now?: number): Promise<"ok" | "slow" | "locked">;
    passwordGood(caller: string): Promise<void>;
    sweep(): Promise<void>;
    private nextWake;
}
export {};
