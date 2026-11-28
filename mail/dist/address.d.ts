export type Address = string | {
    email: string;
    name?: string;
};
export declare class InvalidMessage extends Error {
}
export declare function hasBreak(s: string): boolean;
export declare function oneLine(s: string): string;
export declare function formatAddress(a: Address): string;
