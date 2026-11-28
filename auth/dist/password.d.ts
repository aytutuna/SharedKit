export declare const DEFAULT_STAGES = 6;
export interface PasswordRecord {
    v: 1;
    stages: number;
    salt: string;
    hash: string;
}
export declare function hashPassword(password: string, stages?: number): Promise<PasswordRecord>;
export declare function verifyPassword(password: string, rec: PasswordRecord): Promise<boolean>;
export declare function burnPasswordTime(stages?: number): Promise<void>;
export declare function equal(a: Uint8Array, b: Uint8Array): boolean;
export declare const MIN_PASSWORD = 10;
export declare const MAX_PASSWORD = 256;
export declare function passwordOk(p: unknown): p is string;
