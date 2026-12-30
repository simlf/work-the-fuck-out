// Intent: the landing page's brief asks its running section for an invented recap example that follows the format of
// src/run-recap.ts. site/recap.json holds that example: an invented run, and the title and lines the page prints.
// This fails when the API no longer answers them for that run, so the page cannot keep showing a format the API left.
import { describe, expect, it } from "vitest";
import example from "../../site/recap.json";
import { RUN_CREDIT, runRecap, type RunRecapInput } from "../src/run-recap";

describe("the landing page's recap example", () => {
  it("is the title and the lines the API answers for the example's run", () => {
    expect(runRecap(example.input as RunRecapInput)).toEqual({
      title: example.expect.title,
      description: `${example.expect.lines.join("\n")}\n\n${RUN_CREDIT}`,
    });
  });

  // The page ends its example on its own address, where the API names the one it credits: the words before it are the API's.
  it("credits the plan in the API's words", () => {
    const [words, rest] = example.credit.split("{host}");
    expect(rest).toBe("");
    expect(RUN_CREDIT.startsWith(words)).toBe(true);
  });
});
