import assert from "node:assert/strict";
import test from "node:test";
import { canalPresenceCatalogue } from "./presence.ts";

test("le même partage conserve son salon entre deux ouvertures", async () => {
  const premier = await canalPresenceCatalogue("partage-a", "secret-test");
  const second = await canalPresenceCatalogue("partage-a", "secret-test");
  assert.equal(premier, second);
  assert.match(premier, /^catalogue-presence-[0-9a-f]{64}$/);
});

test("les catalogues distincts utilisent des salons distincts", async () => {
  assert.notEqual(
    await canalPresenceCatalogue("partage-a", "secret-test"),
    await canalPresenceCatalogue("partage-b", "secret-test"),
  );
});
