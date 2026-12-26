/**
 * @bitlathe {
 *   "name": "Sort JSON Keys",
 *   "description": "Recursively sort object keys alphabetically",
 *   "icon": "arrow.up.arrow.down",
 *   "keywords": ["json", "sort", "keys", "alphabetical"],
 *   "detect": "^\\s*[\\{\\[]"
 * }
 */
// JSON.parse rounds a number of more than 15 digits or so (12345678901234567890 becomes 12345678901234567000).
// So each number is read as the text it is written in: "n" and its digits. Other strings get an "s" in front.
function parseKeepingDigits(text) {
    JSON.parse(text);      // says what is wrong with it, if anything is
    return JSON.parse(text.replace(/("(?:[^"\\]|\\.)*")(\s*:)?|-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?/g, function (all, string, colon) {
        if (string === undefined) return '"n' + all + '"';
        return colon === undefined ? '"s' + string.slice(1) : all;
    }));
}
function write(v, pad) {
    if (typeof v === "string") return v[0] === "n" ? v.slice(1) : JSON.stringify(v.slice(1));
    if (v === null || typeof v !== "object") return String(v);
    var isArray = Array.isArray(v), inner = pad + "  ";
    // Written here and not by JSON.stringify, which puts keys that are numbers ("10", "9") before all others.
    var parts = isArray ? v.map(function (x) { return write(x, inner); })
        : Object.keys(v).sort(function (a, b) { return a < b ? -1 : a > b ? 1 : 0; }).map(function (k) { return JSON.stringify(k) + ": " + write(v[k], inner); });
    if (parts.length === 0) return isArray ? "[]" : "{}";
    return (isArray ? "[" : "{") + "\n" + inner + parts.join(",\n" + inner) + "\n" + pad + (isArray ? "]" : "}");
}
function main(input) {
    var parsed;
    try { parsed = parseKeepingDigits(input.text); } catch (e) { input.postError("Not valid JSON: " + e.message); return; }
    input.text = write(parsed, "");
}
