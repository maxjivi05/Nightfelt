import { RegExpMatcher, TextCensor, englishDataset, englishRecommendedTransformers } from "obscenity";

const matcher = new RegExpMatcher({ ...englishDataset.build(), ...englishRecommendedTransformers });
const censor = new TextCensor().setStrategy(ctx => "•".repeat(ctx.matchLength));

export function tidy(text: unknown, limit: number): string {
	if (typeof text !== "string") return "";
	return [...text.normalize("NFC").replace(/[\p{Cc}\p{Cf}\p{Co}]/gu, "").replace(/\s+/g, " ").trim()].slice(0, limit).join("");
}

export function clean(text: string): string {
	return censor.applyTo(text, matcher.getAllMatches(text, true));
}

export function rude(text: string): boolean {
	return matcher.hasMatch(text) || matcher.hasMatch(text.replace(/[^\p{L}\p{N}]/gu, ""));
}
