import assert from "node:assert/strict";
import test from "node:test";
import { collecterPhotosSignees } from "./photos.ts";

test("une photo manquante laisse accessibles toutes les autres photos", () => {
  const urls = collecterPhotosSignees(["a.jpg", "absente.jpg", "b.jpg"], [
    { path: "a.jpg", signedUrl: "https://images.test/a" },
    { path: "absente.jpg", signedUrl: null, error: "Object not found" },
    { path: "b.jpg", signedUrl: "https://images.test/b" },
  ]);
  assert.deepEqual([...urls.keys()], ["a.jpg", "b.jpg"]);
  assert.equal(urls.size, 2);
});

test("une galerie entièrement absente devient une galerie vide", () => {
  assert.equal(collecterPhotosSignees(["absente.jpg"], [
    { error: "Object not found" },
  ]).size, 0);
});

test("associe les URL à leur chemin même si le résultat est réordonné", () => {
  const urls = collecterPhotosSignees(["a.jpg", "b.jpg"], [
    { path: "b.jpg", signedUrl: "https://images.test/b" },
    { path: "a.jpg", signedUrl: "https://images.test/a" },
  ]);
  assert.equal(urls.get("a.jpg"), "https://images.test/a");
  assert.equal(urls.get("b.jpg"), "https://images.test/b");
});
