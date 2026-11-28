export interface Store<T> {
    get(): Promise<T | undefined>;
    put(value: T): Promise<void>;
    erase(): Promise<void>;
    wakeBy(at: number): Promise<void>;
    cancel(): Promise<void>;
}
export interface Deps {
    codeKey(): string | undefined;
    mailer(): import("./email.ts").Mailer;
    brand?(): string;
    defer(task: Promise<unknown>): void;
    stages?(): number;
    mailBudget?(charge?: boolean): Promise<boolean>;
    mailBudgetOpen?(): Promise<boolean>;
    accountExists?(id: string): Promise<boolean>;
    now?(): number;
}
