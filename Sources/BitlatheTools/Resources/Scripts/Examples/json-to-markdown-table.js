/**
 * @bitlathe {
 *   "name": "JSON to Markdown Table",
 *   "description": "Turn a JSON array of objects into a GitHub-flavoured Markdown table",
 *   "icon": "tablecells",
 *   "keywords": ["json", "markdown", "table", "gfm", "convert"],
 *   "detect": "^\\s*\\[\\s*\\{"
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
function compact(v) {
    if (typeof v === "string") return v[0] === "n" ? v.slice(1) : JSON.stringify(v.slice(1));
    if (v === null || typeof v !== "object") return String(v);
    if (Array.isArray(v)) return "[" + v.map(compact).join(",") + "]";
    return "{" + Object.keys(v).map(function (k) { return JSON.stringify(k) + ":" + compact(v[k]); }).join(",") + "}";
}
function escaped(s) { return s.replace(/\|/g, "\\|").replace(/\r?\n/g, " "); }
function cell(v) {
    if (v === null || v === undefined) return "";
    return escaped(typeof v === "string" ? v.slice(1) : compact(v));
}
function main(input) {
    var rows;
    try { rows = parseKeepingDigits(input.text); } catch (e) { input.postError("Not valid JSON: " + e.message); return; }
    if (!Array.isArray(rows) || rows.length === 0) { input.postError("Expected a non-empty JSON array of objects."); return; }
    var cols = [];
    rows.forEach(function (r) {
        if (r === null || typeof r !== "object" || Array.isArray(r)) return;
        Object.keys(r).forEach(function (k) { if (cols.indexOf(k) < 0) cols.push(k); });
    });
    if (cols.length === 0) { input.postError("The array contains no objects."); return; }
    var lines = ["| " + cols.map(escaped).join(" | ") + " |", "| " + cols.map(function () { return "---"; }).join(" | ") + " |"];
    rows.forEach(function (r) {
        var o = (r !== null && typeof r === "object" && !Array.isArray(r)) ? r : {};
        lines.push("| " + cols.map(function (c) { return cell(o[c]); }).join(" | ") + " |");
    });
    input.text = lines.join("\n");
}
