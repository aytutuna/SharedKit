import { type PasswordRecord } from "./password.ts";
import type { Deps, Store } from "./store.ts";
import { type Window } from "./util.ts";
export type { Store };
export declare const identityName: (provider: string, sub: string) => Promise<string>;
interface Session {
    id: string;
    hash: string;
    app: string;
    device: string;
    label: string;
    created: number;
    seen: number;
}
export interface AccountState {
    id: string;
    email: string;
    created: number;
    password?: PasswordRecord;
    identities: {
        id: string;
        provider: string;
    }[];
    sessions: Session[];
    reauth: Window;
    asks?: Record<string, number[]>;
}
export interface Login {
    app: string;
    device: string;
    label: string;
}
export type Signed = {
    ok: true;
    token: string;
    session: string;
} | {
    ok: false;
    why: "bad";
};
export interface Checked {
    account: string;
    session: string;
    app: string;
    device: string;
    fresh: boolean;
}
export type Reauth = "ok" | "bad" | "locked" | "need-fresh";
export declare class AccountCore {
    private store;
    private deps;
    private s?;
    private brand;
    constructor(store: Store<AccountState>, deps: Deps);
    load(): Promise<void>;
    private clock;
    private save;
    private nextWake;
    private notify;
    create(id: string, email: string, password?: PasswordRecord, identity?: {
        id: string;
        provider: string;
    }, now?: number): Promise<boolean>;
    addIdentity(identity: {
        id: string;
        provider: string;
    }): Promise<"ok" | "gone">;
    open(login: Login, now?: number): Promise<Signed>;
    verifyPassword(password: string): Promise<boolean>;
    check(secret: string, now?: number): Promise<Checked | undefined>;
    exists(): boolean;
    alive(session: string, now?: number): Promise<boolean>;
    sessions(current: string): {
        current: boolean;
        id: string;
        app: string;
        device: string;
        label: string;
        created: number;
        seen: number;
    }[];
    revoke(id: string): Promise<boolean>;
    private checkPassword;
    private reauth;
    authorizeEmailChange(password: string | undefined, now?: number): Promise<"ok" | "bad" | "locked">;
    canAsk(kind: string, now?: number): Promise<boolean>;
    ask(kind: string, now?: number): Promise<boolean>;
    setPassword(next: PasswordRecord, current: string | undefined, fresh: boolean, session: string, now?: number): Promise<Reauth>;
    authorizeDelete(fresh: boolean, password: string | undefined, now?: number): Promise<Reauth>;
    mailAddress(): string | undefined;
    setEmail(email: string, keep?: string): Promise<void>;
    me(): {
        email: string;
        created: number;
        providers: string[];
        password: boolean;
        sessions: number;
    } | undefined;
    identityIds(): string[];
    export(): {
        email: string;
        created: number;
        hasPassword: boolean;
        identities: {
            provider: string;
            subjectHash: string;
        }[];
        sessions: {
            id: string;
            app: string;
            device: string;
            label: string;
            created: number;
            seen: number;
        }[];
    } | undefined;
    revokeAll(): Promise<number>;
    erase(): Promise<{
        sessions: number;
        identities: number;
    }>;
    sweep(): Promise<void>;
}
