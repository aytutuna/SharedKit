import type { AccountCore, Checked, Login, Reauth } from "./account.ts";
import type { AddressCore, Sent } from "./address.ts";
import type { IdentityCore } from "./identity.ts";
import { type KeySource, type Provider } from "./oidc.ts";
type Async<T> = {
    [K in keyof T]: T[K] extends (...a: infer A) => infer R ? (...a: A) => Promise<Awaited<R>> : never;
};
export type AddressPort = Async<Pick<AddressCore, "requestSignup" | "requestSignin" | "requestLink" | "requestEmail" | "requestOldCheck" | "notifyChange" | "takeCode" | "dropCode" | "bindAccount" | "unbind" | "account" | "passwordTry" | "passwordGood">>;
export type AccountPort = Async<Pick<AccountCore, "create" | "exists" | "addIdentity" | "open" | "verifyPassword" | "check" | "alive" | "sessions" | "revoke" | "setPassword" | "authorizeDelete" | "authorizeEmailChange" | "canAsk" | "ask" | "mailAddress" | "setEmail" | "me" | "identityIds" | "export" | "erase">>;
export type IdentityPort = Async<Pick<IdentityCore, "account" | "bind" | "claim" | "release" | "use" | "erase">>;
export type OncePort = Async<{
    take(until: number): boolean;
}>;
export interface Directory {
    address(name: string): AddressPort;
    once(name: string): OncePort;
    account(id: string): AccountPort;
    identity(name: string): IdentityPort;
}
export interface AppData {
    erase(account: string): Promise<unknown>;
    export(account: string): Promise<unknown>;
}
export interface ServiceConfig {
    apps: string[];
    appleAudiences?: string;
    googleAudiences?: string;
    keys: KeySource;
    idKey?: string;
    nonceKey?: string;
    stages?: number;
    brand?: string;
    sleep?(ms: number): Promise<void>;
    now?(): number;
}
export type Why = "bad" | "locked" | "refused" | "no-email" | "not-configured" | "bad-email" | "bad-password" | "bad-input" | "limited" | "busy" | "link-code" | "unavailable" | "need-fresh";
export type Entered = {
    ok: true;
    token: string;
    session: string;
    account: unknown;
} | {
    ok: false;
    why: Why;
};
export declare class AccountService {
    private dir;
    private cfg;
    private data;
    constructor(dir: Directory, cfg: ServiceConfig, data?: Record<string, AppData>);
    private clock;
    login(body: Record<string, unknown>): Login | undefined;
    session(authorization: string | null): Promise<Checked | undefined>;
    alive(account: string, session: string): Promise<boolean>;
    private address;
    private entered;
    signup(email: unknown): Promise<Sent | "bad-email">;
    code(email: unknown): Promise<Sent | "bad-email">;
    confirm(email: unknown, code: unknown, password: unknown, login: Login, caller?: string): Promise<Entered>;
    signinCode(email: unknown, code: unknown, login: Login, caller?: string): Promise<Entered>;
    signinPassword(email: unknown, password: unknown, login: Login, caller?: string): Promise<Entered>;
    nonce(): Promise<string | undefined>;
    nonceValid(nonce: unknown): Promise<boolean>;
    spendNonce(nonce: unknown): Promise<boolean>;
    private nonceGood;
    social(provider: Provider, idToken: unknown, nonce: unknown, login: Login, caller?: string): Promise<Entered>;
    confirmLink(email: unknown, code: unknown, login: Login, caller?: string): Promise<Entered>;
    me: (s: Checked) => Promise<{
        email: string;
        created: number;
        providers: string[];
        password: boolean;
        sessions: number;
    } | undefined>;
    sessions: (s: Checked) => Promise<{
        current: boolean;
        id: string;
        app: string;
        device: string;
        label: string;
        created: number;
        seen: number;
    }[]>;
    revoke: (s: Checked, id: string) => Promise<boolean>;
    signout: (s: Checked) => Promise<boolean>;
    setPassword(s: Checked, password: unknown, current: unknown, code?: unknown, caller?: string): Promise<Reauth | "bad-password">;
    passwordCode(s: Checked): Promise<Sent | "bad">;
    changeEmail(s: Checked, email: unknown, password?: unknown): Promise<Sent | "bad-email" | "need-fresh" | "bad" | "locked">;
    confirmEmail(s: Checked, email: unknown, code: unknown, caller?: string, oldCode?: unknown): Promise<"ok" | "bad" | "bad-email" | "need-fresh" | "mail-failed">;
    export(s: Checked): Promise<{
        account: {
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
        apps: Record<string, unknown>;
    }>;
    delete(s: Checked, password?: unknown): Promise<{
        ok: false;
        why: "bad" | "locked" | "need-fresh";
        deleted?: undefined;
    } | {
        ok: true;
        deleted: {
            apps: Record<string, unknown>;
            sessions: number;
            identities: number;
            account: boolean;
        };
        why?: undefined;
    }>;
}
export {};
