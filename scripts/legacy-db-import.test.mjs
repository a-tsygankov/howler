// Unit tests for the one-off legacy D1 import (scripts/legacy-db-import.mjs).
import assert from "node:assert/strict";
import { test } from "node:test";
import { splitStatements, transform } from "./legacy-db-import.mjs";

const DUMP = [
    "PRAGMA defer_foreign_keys=TRUE;",
    `INSERT INTO "d1_migrations" ("id","name") VALUES(1,'0000_init.sql');`,
    `INSERT INTO "a" ("id","note") VALUES('x','it''s; split
over lines');`,
    `INSERT INTO "b" ("id") VALUES(2);`,
    `INSERT INTO "a" ("id","note") VALUES('y',NULL);`,
    `INSERT INTO "sqlite_sequence" ("name","seq") VALUES('b',2);`
].join("\n");

test("splitStatements ignores ; and newlines inside quoted values", () => {
    assert.equal(splitStatements(DUMP).length, 6);
    assert.throws(() => splitStatements("INSERT INTO \"a\" VALUES('open;"), /inside a statement/);
});

test("transform prefixes app tables and drops wrangler bookkeeping", () => {
    const { sql, counts } = transform(DUMP, "p_", ["a", "b"]);
    assert.deepEqual(counts, { a: 2, b: 1 });
    assert.match(sql, /^PRAGMA defer_foreign_keys=TRUE;\n/);
    assert.match(sql, /INSERT INTO "p_a" \("id","note"\) VALUES\('x','it''s; split\nover lines'\);/);
    assert.doesNotMatch(sql, /d1_migrations|sqlite_sequence/);
    assert.doesNotMatch(sql, /INSERT INTO "(a|b)"/);
});

test("transform refuses rows for a table it was not told about", () => {
    assert.throws(() => transform(DUMP, "p_", ["a"]), /unknown table "b"/);
});

test("transform empties seeded tables before copying into them", () => {
    const { sql, counts } = transform(DUMP, "p_", ["a", "b"], ["b"]);
    assert.deepEqual(counts, { a: 2, b: 1 });
    assert.match(sql, /^PRAGMA defer_foreign_keys=TRUE;\nDELETE FROM "p_b";\n/);
    assert.throws(() => transform(DUMP, "p_", ["a", "b"], ["c"]), /--replace c is not in --tables/);
});

test("transform writes --last tables after every other table", () => {
    const { sql } = transform(DUMP, "p_", ["a", "b"], [], ["a"]);
    const order = [...sql.matchAll(/INSERT INTO "(p_\w+)"/g)].map(m => m[1]);
    assert.deepEqual(order, ["p_b", "p_a", "p_a"]);
    assert.throws(() => transform(DUMP, "p_", ["a", "b"], [], ["c"]), /--last c is not in --tables/);
});
