#!/usr/bin/env node
/**
 * One-off copy of this app's data from its own (legacy) D1 database into
 * the shared `feedme2-db`, where every table of this app carries a prefix.
 *
 * Why: the Cloudflare free plan allows 10 D1 databases per account, so the
 * small apps were consolidated into feedme2-db (Dec 2026). The legacy
 * database is kept (not deleted) until the app is verified on the shared one.
 *
 * Runs from the deploy job, after `wrangler d1 migrations apply` created the
 * prefixed tables and before `wrangler deploy` switches the worker over:
 *
 *   node legacy-db-import.mjs --legacy wyrd-db --target DB --prefix wyrd_ \
 *     --tables telemetry_events,duel_log --out ../../legacy-export \
 *     [--replace fetch_gate] [--last homes] [--local]
 *
 * --replace names tables that a migration seeds (so they are never empty on
 * a fresh database): the import empties them first and then copies the
 * legacy rows, so the result is an exact copy of the legacy data.
 *
 * --last names tables whose rows are written after every other table's.
 * howler's triggers bump homes.update_counter on each child-row insert;
 * inserting homes last keeps the legacy counter values exactly (the
 * triggers then find no home row to bump). Foreign keys are deferred, so
 * the order is otherwise free.
 *
 * Idempotent through the `<prefix>legacy_import` marker table (created by
 * the baseline migration):
 *   - marker row present            -> already imported, do nothing;
 *   - every target table empty      -> export, rewrite, import, verify, mark;
 *   - some target table has rows    -> refuse (half-done import or writes
 *                                      before the import): a person decides.
 *
 * `transform` is exported for the unit test; nothing here prints row data.
 */
import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

/** Tables wrangler's export emits that must never be copied. */
const SKIP = /^(d1_migrations|sqlite_sequence|_cf_.*)$/;

/**
 * Split a wrangler `d1 export --no-schema` dump into statements. A string
 * value may contain `;` or a newline, so statements end only at a `;` that
 * is outside a single-quoted literal (SQLite escapes a quote as '').
 */
export function splitStatements(sql) {
    const out = [];
    let start = 0;
    let inStr = false;
    for (let i = 0; i < sql.length; i++) {
        const c = sql[i];
        if (c === "'") inStr = !inStr; // '' toggles twice: still inside
        else if (c === ";" && !inStr) {
            const stmt = sql.slice(start, i + 1).trim();
            if (stmt) out.push(stmt);
            start = i + 1;
        }
    }
    const tail = sql.slice(start).trim();
    if (tail) throw new Error("dump ends inside a statement: " + tail.slice(0, 40));
    return out;
}

const INSERT = /^INSERT INTO "([^"]+)" /;

/**
 * Rewrite the dump for the shared database: keep only INSERTs into the
 * app's known tables, renamed with the prefix. An INSERT into a table that
 * is neither known nor skipped fails loudly, so a table added to the app
 * after this script was written cannot be dropped silently.
 * Returns the SQL to import and the row count per (unprefixed) table.
 */
export function transform(dump, prefix, tables, replace = [], last = []) {
    const known = new Set(tables);
    for (const t of replace) if (!known.has(t)) throw new Error(`--replace ${t} is not in --tables`);
    for (const t of last) if (!known.has(t)) throw new Error(`--last ${t} is not in --tables`);
    const deferred = [];
    const counts = Object.fromEntries(tables.map(t => [t, 0]));
    const kept = [];
    for (const stmt of splitStatements(dump)) {
        if (/^PRAGMA /i.test(stmt)) continue;
        const m = INSERT.exec(stmt);
        if (!m) throw new Error("unexpected statement in dump: " + stmt.slice(0, 60));
        const table = m[1];
        if (SKIP.test(table)) continue;
        if (!known.has(table)) throw new Error(`dump has rows for unknown table "${table}"`);
        counts[table]++;
        const out = `INSERT INTO "${prefix}${table}" ` + stmt.slice(m[0].length);
        (last.includes(table) ? deferred : kept).push(out);
    }
    // Rows reference each other (FKs, triggers); D1 enforces foreign keys,
    // so defer the checks to the end of the import like the dump does.
    const clear = replace.map(t => `DELETE FROM "${prefix}${t}";`);
    return { sql: ["PRAGMA defer_foreign_keys=TRUE;", ...clear, ...kept, ...deferred].join("\n") + "\n", counts };
}

function parseArgs(argv) {
    const args = { local: false };
    for (let i = 0; i < argv.length; i++) {
        const a = argv[i];
        if (a === "--local") args.local = true;
        else if (a.startsWith("--")) args[a.slice(2)] = argv[++i];
    }
    for (const k of ["legacy", "target", "prefix", "tables", "out"]) {
        if (!args[k]) throw new Error(`missing --${k}`);
    }
    const list = v => (v ?? "").split(",").map(s => s.trim()).filter(Boolean);
    args.tables = list(args.tables);
    args.replace = list(args.replace);
    args.last = list(args.last);
    return args;
}

function wrangler(args, mode) {
    try {
        return execFileSync("npx", ["wrangler", ...args, mode], {
            encoding: "utf8",
            env: { ...process.env, WRANGLER_SEND_METRICS: "false" },
            stdio: ["ignore", "pipe", "pipe"],
            maxBuffer: 64 * 1024 * 1024
        });
    } catch (err) {
        // Keep wrangler's own explanation: it is what a person needs to fix
        // the run, and it ends up in the CI annotation below.
        const said = `${err.stderr ?? ""}\n${err.stdout ?? ""}`
            .replace(/\x1b\[[0-9;]*m/g, "")
            .split("\n")
            .filter(l => /error|✘|fail|constraint|too|limit|code/i.test(l))
            .slice(0, 6)
            .join(" | ");
        throw new Error(`wrangler ${args.slice(0, 2).join(" ")} failed: ${said || err.message}`);
    }
}

function query(db, sql, mode) {
    const out = wrangler(["d1", "execute", db, "--json", "--command", sql], mode);
    const parsed = JSON.parse(out.slice(out.indexOf("[")));
    return parsed[0].results;
}

function main() {
    const a = parseArgs(process.argv.slice(2));
    const mode = a.local ? "--local" : "--remote";
    const marker = `${a.prefix}legacy_import`;
    const log = msg => console.log(`[legacy-db-import] ${msg}`);

    const done = query(a.target, `SELECT source, imported_at FROM ${marker}`, mode);
    if (done.length > 0) {
        log(`already imported from ${done[0].source}; nothing to do`);
        return;
    }
    const countSql = a.tables
        .map(t => `(SELECT count(*) FROM "${a.prefix}${t}") AS "${t}"`)
        .join(", ");
    const before = query(a.target, `SELECT ${countSql}`, mode)[0];
    // Seeded tables are never empty on a fresh database; the import replaces them.
    const busy = a.tables.filter(t => before[t] !== 0 && !a.replace.includes(t));
    if (busy.length > 0) {
        throw new Error(
            `target tables already hold rows (${busy.map(t => a.prefix + t).join(", ")}) ` +
            `but ${marker} is empty: refusing to import over them`
        );
    }

    mkdirSync(a.out, { recursive: true });
    const full = join(a.out, `${a.legacy}.full.sql`);
    const data = join(a.out, `${a.legacy}.data.sql`);
    const rewritten = join(a.out, `${a.legacy}.import.sql`);
    // Full dump (schema + data) is the backup kept as a CI artifact.
    wrangler(["d1", "export", a.legacy, "--output", full], mode);
    wrangler(["d1", "export", a.legacy, "--no-schema", "--output", data], mode);
    const { sql, counts } = transform(readFileSync(data, "utf8"), a.prefix, a.tables, a.replace, a.last);
    writeFileSync(rewritten, sql);
    log(`exported ${a.legacy}: ${JSON.stringify(counts)}`);

    wrangler(["d1", "execute", a.target, "--yes", "--file", rewritten], mode);

    const after = query(a.target, `SELECT ${countSql}`, mode)[0];
    const wrong = a.tables.filter(t => after[t] !== counts[t]);
    if (wrong.length > 0) {
        throw new Error(
            "row counts differ after import: " +
            wrong.map(t => `${t} expected ${counts[t]} got ${after[t]}`).join("; ")
        );
    }
    const total = Object.values(counts).reduce((s, n) => s + n, 0);
    query(
        a.target,
        `INSERT INTO ${marker} (source, imported_at, row_counts) VALUES ('${a.legacy}', ${Date.now()}, '${JSON.stringify(counts)}')`,
        mode
    );
    log(`imported ${total} rows into ${a.target}; counts verified`);
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
    try {
        main();
    } catch (err) {
        console.error(`[legacy-db-import] FAILED: ${err.message}`);
        // An annotation is readable from the checks API without the log.
        if (process.env.GITHUB_ACTIONS) {
            console.log(`::error title=legacy-db-import::${err.message.replace(/\r?\n/g, " ").slice(0, 900)}`);
        }
        process.exit(1);
    }
}
