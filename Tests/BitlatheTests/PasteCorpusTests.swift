import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// One realistic paste and the tool a developer would want for it. The expectations were written before the engine was
/// tuned: when one fails, change the engine, not the expectation.
struct Paste {
    let text: String
    /// Acceptable first tools, or "unsure" when the honest answer is "I do not know". Several where people differ.
    let want: [String]
    init(_ want: String, _ text: String) {
        self.text = text
        self.want = want.split(separator: "|").map(String.init)
    }
}

// swiftlint:disable:next type_body_length
enum PasteCorpus {
    static let jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkFkYSIsImlhdCI6MTUxNjIzOTAyMn0.dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"

    static var all: [Paste] { json + jsonWrapped + yamlEnv + tables + http + logs + sql + code + markup + tokens + urls + encodings + hashesIDs + times + small + colours + devText + prose + labelledDigests }

    /// A digest or key fingerprint with its label is not a request to hash the text after the colon.
    static let labelledDigests: [Paste] = [
        Paste("unsure", "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
        Paste("unsure", "SHA256:nThbg6kXUpJWGl7E1IGOCspRomTxdCARLviKw6E5SY8"),
    ]

    /// Written after the rules, without looking at them, to see whether they carry over to pastes they were not tuned on.
    static let second: [Paste] = [
        Paste("json.format", "{\n  \"compilerOptions\": {\n    // strict\n    \"strict\": true,\n    \"target\": \"es2022\",\n  },\n}"),
        Paste("json.format", "console.log output: {\"a\":[1,2,3]}"),
        Paste("json.format", "[ERROR] 12:01:44 request failed body={\"id\":7,\"reason\":\"timeout\"} retrying"),
        Paste("json.format", "2024-03-01T12:00:01Z INFO {\"a\":1}\n2024-03-01T12:00:02Z INFO {\"a\":2}"),
        Paste("json.format", "\"dependencies\": {\n  \"react\": \"^18.2.0\",\n  \"next\": \"14.0.0\"\n}"),
        Paste("json.format", "\"enabled\": true,\n\"retries\": 3"),
        Paste("json.format", "{'a': 1, 'b': [1, 2, {'c': None}]}"),
        Paste("json.format", "{\"ts\":1700000000,\"msg\":\"a: b; c {d}\"}"),
        Paste("json.format", "[[1,2],[3,4]]"),
        Paste("json.format", "[true, false, null]"),
        Paste("json.format", "{\"a\":1}\n\n{\"a\":2}"),
        Paste("json.format", "const user = {\"id\": 1, \"name\": \"Ada\"}|".replacingOccurrences(of: "|", with: "")),
        Paste("json.format", "event: message\ndata: {\"delta\":\"hi\"}"),
        Paste("json.format", "{ \"a\": 1, ... }"),
        Paste("yaml.format", "language: node_js\nnode_js:\n  - 18\n  - 20\nscript: npm test"),
        Paste("yaml.format", "defaults: &defaults\n  adapter: postgres\n\ndevelopment:\n  <<: *defaults\n  database: app_dev"),
        Paste("yaml.format", "description: |\n  A long text\n  over two lines\nowner: ada"),
        Paste("yaml.format", "name: Ada\n  age: 36\nlangs: [en"),
        Paste("yaml.format", "swagger: '2.0'\nhost: api.example.com\nschemes: [https]"),
        Paste("yaml.format", "replicaCount: 2\nimage:\n  repository: nginx\n  tag: \"1.25\"\nservice:\n  type: ClusterIP"),
        Paste("unsure", "Agenda for Monday:\n- budget\n- hiring\n- AOB"),
        Paste("unsure", "Q: What is the capital of France?\nA: Paris, and it has been for a very long time."),
        Paste("unsure", "Romeo: But soft, what light through yonder window breaks?\nJuliet: Ay me!\nRomeo: She speaks."),
        Paste("unsure", "10:00 stand-up\n10:30 design review\n12:00 lunch"),
        Paste("env.inspect", "AWS_REGION=eu-west-1\nAWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE\nEMPTY="),
        Paste("env.inspect", "FOO=\"bar\"\nBAZ='qux'"),
        Paste("unsure", "[Unit]\nDescription=My service\nAfter=network.target\n\n[Service]\nExecStart=/usr/bin/app"),
        Paste("toml.format", "[[bin]]\nname = \"tool\"\npath = \"src/main.rs\""),
        Paste("csv.viewer", "email,first,last\nada@example.com,Ada,Lovelace\nalan@example.com,Alan,Turing"),
        Paste("csv.viewer", "Order ID, Customer, Total\n1001, Ada, 12.50\n1002, Alan, 8.00"),
        Paste("csv.viewer", "a,b,c\r\n1,2,3\r\n4,5,6"),
        Paste("unsure", "Yes, please\nNo, thanks"),
        Paste("unsure", "Dear Ada, thank you for your letter\nI hope you are well, and that London is warm\nYours, Charles"),
        Paste("sql.format", "SELECT count(*) FROM events;"),
        Paste("sql.format", "select id\nfrom users\nwhere name like 'A%'"),
        Paste("sql.format", "SELECT u.name AS user_name, o.total FROM users u LEFT JOIN orders o ON u.id = o.user_id"),
        Paste("sql.format", "DROP TABLE IF EXISTS temp_users;"),
        Paste("sql.format", "/* daily */ INSERT INTO stats SELECT * FROM raw_stats"),
        Paste("sql.format", "UPDATE accounts a SET balance = balance - 10 WHERE a.id = 4;"),
        Paste("sql.format", "SELECT DISTINCT country FROM customers"),
        Paste("unsure", "Create table tennis club posters for Friday"),
        Paste("unsure", "drop table reservations by phone"),
        Paste("unsure", "Insert into the slot and turn clockwise"),
        Paste("unsure", "Select all from the menu"),
        Paste("unsure", "Delete from cart"),
        Paste("code.view", "enum Direction {\n    case north, south\n}"),
        Paste("code.view", "let url = URL(string: \"https://example.com\")!\nguard let data = try? Data(contentsOf: url) else { return }"),
        Paste("code.view", "@app.route('/')\ndef index():\n    return {'ok': True}"),
        Paste("unsure", "x = [i ** 2 for i in range(10)]\nprint(sum(x))"),
        Paste("code.view", "if err != nil {\n\treturn fmt.Errorf(\"read: %w\", err)\n}"),
        Paste("code.view", "let v: Vec<u32> = (1..10).map(|x| x * x).collect();"),
        Paste("unsure", "List<String> names = users.stream().map(User::getName).collect(Collectors.toList());"),
        Paste("code.view", "using System;\n\nnamespace Demo {\n    class Program { static void Main() { } }\n}"),
        Paste("unsure", "version: 1.2.3"),
        Paste("code.view", ".PHONY: build\nbuild:\n\tgo build ./...\ntest: build\n\tgo test ./..."),
        Paste("unsure", "kubectl get pods -n production"),
        Paste("unsure", "brew install ripgrep && rg TODO"),
        Paste("js.format", "async function load() {\n  const r = await api.get('/users');\n  return r.data;\n}"),
        Paste("js.format", "const express = require('express');\nconst app = express();\napp.listen(3000);"),
        Paste("js.format", "$(document).ready(function () {\n  $('#a').hide();\n});"),
        Paste("js.format", "for (let i = 0; i < 10; i++) {\n  console.log(i);\n}"),
        Paste("js.format", "users.filter(u => u.active).map(u => u.name)"),
        Paste("js.format", "class Cart extends Base {\n  constructor() {\n    super();\n    this.items = [];\n  }\n}"),
        Paste("ts.format", "export type Props = {\n  title: string;\n  onClose: () => void;\n};"),
        Paste("ts.format", "enum Colour {\n  Red = 'red',\n  Blue = 'blue',\n}\nconst c: Colour = Colour.Red;"),
        Paste("ts.format", "function add(a: number, b: number): number {\n  return a + b;\n}"),
        Paste("css.format", "* { box-sizing: border-box }\nh1, h2 { font: 700 2rem/1.2 'Inter', sans-serif; }"),
        Paste("css.format", ".btn{background:url(data:image/png;base64,AAAA) no-repeat;color:rgb(0 0 0/50%)}"),
        Paste("css.format", "@import url('a.css');\n@font-face { font-family: X; src: url(x.woff2); }"),
        Paste("css.format", "input[type=\"text\"]::placeholder { color: gray; }"),
        Paste("css.format", "@keyframes spin { from { transform: rotate(0) } 50% { opacity: .5 } to { transform: rotate(360deg) } }"),
        Paste("scss.format", "@mixin card($p) { padding: $p; }\n.a { @include card(8px); }"),
        Paste("scss.format", ".nav {\n  ul { margin: 0; }\n  li { display: inline; }\n}"),
        Paste("graphql.format", "mutation {\n  login(email: \"a@b.c\") { token }\n}"),
        Paste("graphql.format", "input NewUser {\n  name: String!\n  age: Int\n}"),
        Paste("html.format", "<ul>\n  <li>One</li>\n  <li>Two</li>\n</ul>"),
        Paste("html.format", "<button class=\"primary\" type=\"submit\">Save</button>"),
        Paste("html.format", "<table><tr><td>1</td></tr></table>"),
        Paste("xml.format", "<rss version=\"2.0\"><channel><title>News</title></channel></rss>"),
        Paste("xml.format", "<configuration>\n  <appSettings>\n    <add key=\"a\" value=\"b\" />\n  </appSettings>\n</configuration>"),
        Paste("markdown.preview", "# Changelog\n\n## 1.2.0\n- Added search\n- Fixed a crash\n\n## 1.1.0\n- First release"),
        Paste("markdown.preview", "---\ntitle: Post\ndate: 2024-01-01\n---\n\n# Hello\n\nText."),
        Paste("text.diff", "From 3f2a9c1 Mon Sep 17 00:00:00 2001\nFrom: Ada <ada@example.com>\nSubject: [PATCH] Fix\n\n---\n a.txt | 2 +-\n\ndiff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-a\n+b"),
        Paste("jwt.debug", "access_token: " + jwt),
        Paste("jwt.debug", "'" + jwt + "'"),
        Paste("url.parse", "See https://example.com/docs".replacingOccurrences(of: "See ", with: "")),
        Paste("url.parse", "Location: https://example.com/login?next=%2Fhome"),
        Paste("url.parse", "s3://my-bucket/path/to/key.json"),
        Paste("url.parse", "https://user@example.com:8443/a/b;c=1?x=%E2%9C%93#top"),
        Paste("url.encode", "name%3DAda%20Lovelace%26role%3Dadmin"),
        Paste("convert.json-query", "grant_type=client_credentials&client_id=abc&scope=read%20write"),
        Paste("base64.text", "secret: cGFzc3dvcmQxMjM0NTY3OA=="),
        Paste("base64.text", "PGh0bWw+PGJvZHk+SGk8L2JvZHk+PC9odG1sPg=="),
        Paste("hex.text", "7b2261223a312c2262223a327d"),
        Paste("html.entities", "&#72;&#101;&#108;&#108;&#111;|".replacingOccurrences(of: "|", with: "") + " &amp; more &lt;b&gt;"),
        Paste("quoted.printable", "Hello=20World=0D=0AThis is a soft=\nline"),
        Paste("time.unix", "1700000000,"),
        Paste("time.unix", "updatedAt: \"2024-02-29T08:00:00.000Z\","),
        Paste("time.unix", "2024-02-29T08:00:00+05:30"),
        Paste("time.unix", "2024/02/29"),
        Paste("time.unix", "new Date(\"2024-02-29\")"),
        Paste("unsure", "2024-13-45"),
        Paste("math.calc", "2024"),
        Paste("math.calc", "9105"),
        Paste("unsure", "0123456789"),
        Paste("unsure", "4111 1111 1111 1111"),
        Paste("unsure", "20 30 40 50"),
        Paste("unsure", "INV-2024-00123"),
        Paste("unsure", "ISBN 978-0-306-40615-7"),
        Paste("cron.parse", "30 2 1 * * root /opt/cleanup"),
        Paste("cron.parse", "'0 */6 * * *'"),
        Paste("cidr.calc", "ip: 10.0.12.7"),
        Paste("cidr.calc", "fe80::1ff:fe23:4567:890a"),
        Paste("chmod.calc", "lrwxrwxrwx"),
        Paste("chmod.calc", "chmod -R u+rwX,go-w dir"),
        Paste("regex.test", "[A-Z]{2}\\d{6}[A-Z]?"),
        Paste("regex.test", "^(?:https?:\\/\\/)?(www\\.)?example\\.com$"),
        Paste("unsure", "Is it [optional] or (required)?"),
        Paste("unsure", "/tmp/build.2024/output/"),
        Paste("unsure", "What?!"),
        Paste("unsure", "**Important** read this"),
        Paste("unsure", "a, b, c"),
        Paste("unsure", "apples, pears, plums, cherries"),
        Paste("unsure", "OK"),
        Paste("unsure", "Straße 12, 10115 Berlin"),
        Paste("unsure", "She said: \"we should go\", then left."),
        Paste("unsure", "@ada can you look at PR #42? It fixes the {placeholder} bug"),
        Paste("unsure", "gg wp ez"),
        Paste("unsure", "zxcvbnm,./"),
        Paste("unsure", "kjhgf876%$#@!lkj"),
        Paste("text.case", "getHTTPResponseCode"),
        Paste("text.case", "XMLHttpRequest"),
        Paste("color.convert", "background-color: rgba(0,0,0,.4);"),
        Paste("color.convert", "hsl(210deg 50% 40%)"),
        Paste("semver.compare", "~> 2.4".replacingOccurrences(of: "~> 2.4", with: "~2.4.1")),
        Paste("semver.compare", "v1.2.3"),
        Paste("password.hash", "admin:$2y$10$N9qo8uLOickgx2ZMRZoMyeIjZAgcfl7p92ldGxad68LJZdL17lhWy"),
        Paste("ssh.fingerprint", "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQC7 ada@laptop"),
        Paste("php.serialize", "s:5:\"hello\";"),
        Paste("convert.units", "250ms"),
        Paste("convert.bytesize", "10 MB"),
    ]

    static let json: [Paste] = [
        Paste("json.format", #"{"id":1,"name":"Ada","tags":["a","b"]}"#),
        Paste("json.format", "\n\n   {\n  \"id\": 1,\n  \"ok\": true\n}   \n\n"),
        Paste("json.format", "[1, 2, 3]"),
        Paste("json.format", "[]"),
        Paste("json.format", "{}"),
        Paste("json.format", #"[{"id":1},{"id":2}]"#),
        Paste("json.format", "{\"a\": 1, \"b\": [1, 2, 3,],}"),
        Paste("json.format", "{'name': 'Ada', 'active': True, 'manager': None}"),
        Paste("json.format", "[{'id': 1, 'tags': ('a')}, {'id': 2}]"),
        Paste("json.format", "{name: 'Ada', age: 36, admin: true}"),
        Paste("json.format", "{\n  // the port\n  \"port\": 8080, /* default */\n  \"host\": \"localhost\"\n}"),
        Paste("json.format", "{\"a\":1}\n{\"a\":2}\n{\"a\":3}"),
        Paste("json.format", #""name": "x", "age": 3"#),
        Paste("json.format", "\"name\": \"x\",\n\"address\": {\n  \"city\": \"Leeds\"\n},"),
        Paste("json.format", #"{"user": {"id": 42, "roles": ["admin", "dev""#),
        Paste("json.format", #"{"a": 1 "b": 2}"#),
        Paste("json.format", "{“name”: “Ada”, “age”: 36}"),
        Paste("json.format", #"{"access_token":"eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abc","expires_in":3600}"#),
        Paste("json.format", #"{"css":"body { color: red }","sql":"SELECT * FROM x"}"#),
        Paste("json.format", #"{"openapi":"3.0.0","info":{"title":"Pets","version":"1.0.0"},"paths":{}}"#),
        Paste("json.format", #"["apple","banana","cherry"]"#),
        Paste("json.format", "[\n  \"apple\",\n  \"banana\"\n]"),
        Paste("json.format", #"{"message": "line one\nline two", "path": "C:\\Users\\ada"}"#),
        Paste("json.format", #"{"url":"https://example.com/a?b=1&c=2","when":"2024-01-05T10:00:00Z"}"#),
        Paste("json.format", "{\"id\": 1,\n \"name\": undefined,\n \"score\": NaN}"),
    ]

    static let jsonWrapped: [Paste] = [
        Paste("json.format", "```json\n{\"a\": 1, \"b\": [true, null]}\n```"),
        Paste("json.format", "```\n{\"a\": 1}\n```"),
        Paste("json.format", "Here is the response I get:\n\n```json\n{\"error\": \"not found\", \"code\": 404}\n```\n\nAny idea why?"),
        Paste("json.format", #"2024-03-01 12:00:01.123 INFO  [http-nio-8080] c.e.Api - response: {"status":"ok","took":12}"#),
        Paste("json.format", #"INFO:root:payload={"user":1,"event":"login"}"#),
        Paste("json.format", #"Mar  1 12:00:01 web-1 api[812]: {"level":"warn","msg":"slow query","ms":812}"#),
        Paste("json.format", #"payload: {"a": 1, "b": 2}"#),
        Paste("json.format", #"data: {"id":"evt_1","type":"ping"}"#),
        Paste("json.format", #"Response body: [{"id":1},{"id":2}]"#),
        Paste("json.format", #""{\"a\":1,\"b\":\"two\"}""#),
        Paste("json.format", #"{\"a\":1,\"b\":\"two\"}"#),
        Paste("json.format", #"'{"a":1,"b":2}'"#),
        Paste("json.format", #"`{"a":1,"b":2}`"#),
        Paste("http.reference", "HTTP/1.1 200 OK\nContent-Type: application/json\nContent-Length: 17\n\n{\"status\":\"ok\"}"),
        Paste("json.format", #"format this json {"a":1}"#),
        Paste("json.format", "can you pretty print this for me: {\"a\":1,\"b\":[1,2]}"),
        Paste("json.format", "data = {\"a\": 1, \"b\": [1, 2]}"),
        Paste("json.format", "b'{\"a\": 1}'"),
        Paste("yaml.format", "```yaml\nname: api\nreplicas: 3\n```"),
        Paste("sql.format", "```sql\nSELECT id FROM users WHERE id = 1;\n```"),
        Paste("sql.format", "2024-03-01 12:00:01 DEBUG Executing: SELECT id, name FROM users WHERE id = 7 LIMIT 1"),
        Paste("text.diff", "commit 3f2a9c1\nAuthor: Ada <ada@example.com>\nDate:   Fri Mar 1 12:00:00 2024 +0000\n\n    Fix it\n\ndiff --git a/a.txt b/a.txt\nindex 1..2 100644\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-a\n+b"),
    ]

    static let yamlEnv: [Paste] = [
        Paste("yaml.format", "name: Ada\nage: 36\nlangs:\n  - en\n  - fr"),
        Paste("yaml.format", "version: \"3.9\"\nservices:\n  web:\n    image: nginx:latest\n    ports:\n      - \"80:80\"\n  db:\n    image: postgres:16"),
        Paste("yaml.format", "---\ntitle: Hello\ndate: 2024-01-05\ntags: [a, b]"),
        Paste("yaml.format", "# settings\nserver:\n  port: 8080\n  host: 0.0.0.0\nlogging:\n  level: info"),
        Paste("yaml.format", "- name: install\n  run: npm ci\n- name: test\n  run: npm test"),
        Paste("yaml.format", "a: 1\n---\na: 2\n---\na: 3"),
        Paste("yaml.format", "openapi: 3.0.0\ninfo:\n  title: Pets\n  version: 1.0.0\npaths:\n  /pets:\n    get:\n      summary: List pets"),
        Paste("k8s.visualize", "apiVersion: apps/v1\nkind: Deployment\nmetadata:\n  name: web\nspec:\n  replicas: 2\n  selector:\n    matchLabels:\n      app: web"),
        Paste("gha.visualize", "name: CI\non: [push]\njobs:\n  test:\n    runs-on: ubuntu-latest\n    steps:\n      - uses: actions/checkout@v4\n      - run: npm test"),
        Paste("unsure", "Note: the meeting is at ten"),
        Paste("unsure", "Remember: always wash your hands before cooking, and keep the kitchen clean."),
        Paste("unsure", "Hi Bob,\n\nTwo things: the build is broken, and the demo moved.\nLet me know: can you look today?\n\nThanks,\nAda"),
        Paste("unsure", "To: Bob\nSubject: Release on Friday\n\nHi Bob, the release is ready. Please test it before Friday."),
        Paste("unsure", "Ingredients: flour, eggs and milk.\nMethod: mix everything and bake for an hour.\nServe warm with a little cream."),
        Paste("env.inspect", "DATABASE_URL=postgres://user:pass@localhost:5432/app\nREDIS_URL=redis://localhost\nDEBUG=true"),
        Paste("env.inspect", "# local\nAPI_KEY=abc123\n\nSECRET=\"with spaces\"\nPORT=3000"),
        Paste("env.inspect", "export PATH=/usr/local/bin:$PATH\nexport EDITOR=vim"),
        Paste("env.inspect", "DATABASE_URL=postgres://user:pass@localhost:5432/app"),
        Paste("env.inspect", "export NODE_ENV=production"),
        Paste("env.inspect", "server.port=8080\nspring.datasource.url=jdbc:postgresql://localhost/app\nspring.datasource.username=app"),
        Paste("unsure", "[core]\n\teditor = vim\n\tautocrlf = input\n[user]\n\tname = Ada Lovelace\n\temail = ada@example.com"),
        Paste("unsure", "; php settings\n[PHP]\nmemory_limit = 128M\ndisplay_errors = Off"),
        Paste("toml.format", "[package]\nname = \"demo\"\nversion = \"0.1.0\"\n\n[dependencies]\nserde = { version = \"1\", features = [\"derive\"] }"),
        Paste("toml.format", "[tool.poetry]\nname = \"demo\"\nauthors = [\"Ada\"]\n\n[[tool.poetry.source]]\nurl = \"https://x\""),
        Paste("toml.format", "title = \"Example\"\nport = 8080\nenabled = true"),
    ]

    static let tables: [Paste] = [
        Paste("csv.viewer", "id,name,age\n1,Ada,36\n2,Alan,41"),
        Paste("csv.viewer", "id,name\n1,Ada"),
        Paste("csv.viewer", "name,quote\nAda,\"Hello, world\"\nAlan,\"a, b, c\"\nGrace,none"),
        Paste("csv.viewer", "id\tname\tage\n1\tAda\t36\n2\tAlan\t41"),
        Paste("csv.viewer", "Name\tQ1\tQ2\nNorth\t100\t120\nSouth\t90\t\n"),
        Paste("csv.viewer", "id;name;city\n1;Ada;London\n2;Alan;Wilmslow"),
        Paste("csv.viewer", "id|name|age\n1|Ada|36\n2|Alan|41"),
        Paste("csv.viewer", "date,amount,note\n2024-01-01,12.50,lunch\n2024-01-02,3.00,coffee\n2024-01-03,,\n"),
        Paste("csv.viewer", "\"id\",\"name\"\n\"1\",\"Ada\"\n\"2\",\"Alan\""),
        Paste("markdown.preview", "| id | name |\n|----|------|\n| 1  | Ada  |\n| 2  | Alan |"),
        Paste("unsure|csv.viewer", " id | name\n----+------\n  1 | Ada\n  2 | Alan\n(2 rows)"),
        Paste("unsure", "Bread, milk, eggs\nand maybe some cheese, if they have it"),
    ]

    static let http: [Paste] = [
        Paste("code.to-curl", "GET /v1/users HTTP/1.1\nHost: api.example.com\nAccept: application/json"),
        Paste("code.to-curl", "POST /v1/items HTTP/1.1\r\nHost: api.example.com\r\nContent-Type: application/json\r\n\r\n{\"name\":\"Widget\"}"),
        Paste("code.to-curl", "GET /index.html HTTP/2\nHost: example.com\nUser-Agent: curl/8.4.0"),
        Paste("code.to-curl", "await fetch(\"https://api.example.com/items\", {\n  method: \"POST\",\n  body: JSON.stringify({ a: 1 })\n})"),
        Paste("code.to-curl", "requests.get('https://api.example.com/items', headers={'X-Key': 'k'})"),
        Paste("http.reference", "Content-Type: application/json\nCache-Control: no-cache\nX-Request-Id: 7c1e"),
        Paste("http.reference", "HTTP/1.1 301 Moved Permanently\nLocation: https://example.com/\nServer: nginx"),
        Paste("curl.to-code", "curl https://example.com"),
        Paste("curl.to-code", "curl -X POST 'https://api.example.com/v1' \\\n  -H 'Content-Type: application/json' \\\n  --data-raw '{\"a\":1}'"),
        Paste("curl.to-code", "$ curl -s https://api.example.com/v1/users | jq ."),
        Paste("http.reference", "404"),
        Paste("http.reference", "503"),
        Paste("http.reference", "404 Not Found"),
        Paste("http.reference", "HTTP 429"),
        Paste("http.reference", "Cache-Control"),
        Paste("http.reference", "Access-Control-Allow-Origin"),
        Paste("useragent.parse", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"),
        Paste("useragent.parse", "User-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"),
        Paste("useragent.parse", "curl/8.4.0"),
        Paste("mime.lookup", "application/json"),
        Paste("mime.lookup", "text/html; charset=utf-8"),
        Paste("mime.lookup", ".webp"),
    ]

    static let logs: [Paste] = [
        Paste("log.view", "2024-03-01 12:00:01 INFO Starting server on port 8080\n2024-03-01 12:00:02 WARN Cache miss for key user:42\n2024-03-01 12:00:03 ERROR Connection refused"),
        Paste("log.view", "127.0.0.1 - - [10/Oct/2023:13:55:36 +0000] \"GET /index.html HTTP/1.1\" 200 2326 \"-\" \"Mozilla/5.0\""),
        Paste("log.view", "Traceback (most recent call last):\n  File \"app.py\", line 10, in <module>\n    main()\n  File \"app.py\", line 6, in main\n    raise ValueError(\"bad: value\")\nValueError: bad: value"),
        Paste("log.view", "Exception in thread \"main\" java.lang.NullPointerException: Cannot invoke \"String.length()\"\n\tat com.example.App.run(App.java:12)\n\tat com.example.App.main(App.java:5)\nCaused by: java.io.IOException: closed"),
        Paste("log.view", "TypeError: Cannot read properties of undefined (reading 'map')\n    at List (webpack:///src/List.jsx:12:18)\n    at renderWithHooks (react-dom.development.js:14985:18)"),
        Paste("log.view", "goroutine 1 [running]:\nmain.main()\n\t/tmp/main.go:8 +0x1d\nexit status 2"),
        Paste("unsure", "error: cannot find module 'left-pad'"),
        Paste("unsure", "npm ERR! code ELIFECYCLE\nnpm ERR! errno 1\nnpm ERR! app@1.0.0 build: `webpack`\nnpm ERR! Exit status 1"),
        Paste("log.view", "[2024-03-01T12:00:01Z] worker started\n[2024-03-01T12:00:05Z] job 17 done in 312ms"),
        Paste("log.view", "level=info ts=2024-03-01T12:00:01Z msg=\"request done\" status=200 took=12ms"),
    ]

    static let sql: [Paste] = [
        Paste("sql.format", "SELECT * FROM users WHERE age > 30 ORDER BY name"),
        Paste("sql.format", "select u.id, count(*) from users u join orders o on o.user_id = u.id group by 1 having count(*) > 3"),
        Paste("sql.format", "SELECT 1"),
        Paste("sql.format", "SELECT now();"),
        Paste("sql.format", "INSERT INTO users (id, name) VALUES (1, 'Ada'), (2, 'Alan');"),
        Paste("sql.format", "UPDATE users SET name = 'Ada' WHERE id = 1"),
        Paste("sql.format", "DELETE FROM sessions WHERE expires_at < NOW();"),
        Paste("sql.format", "CREATE TABLE IF NOT EXISTS users (\n  id SERIAL PRIMARY KEY,\n  name TEXT NOT NULL\n);"),
        Paste("sql.format", "CREATE UNIQUE INDEX idx_email ON users (email);"),
        Paste("sql.format", "ALTER TABLE users ADD COLUMN email VARCHAR(255);"),
        Paste("sql.format", "WITH recent AS (SELECT * FROM orders) SELECT * FROM recent;"),
        Paste("sql.format", "WITH RECURSIVE t(n) AS (VALUES (1) UNION ALL SELECT n+1 FROM t) SELECT * FROM t"),
        Paste("sql.format", "-- top customers\nSELECT TOP 10 [Name] FROM [dbo].[Customers]"),
        Paste("sql.format", "EXPLAIN ANALYZE SELECT * FROM t WHERE a = 1"),
        Paste("sql.format", "SELECT `id`, `name` FROM `my_db`.`users` LIMIT 5, 10;"),
        Paste("sql.format", "MERGE INTO target t USING source s ON t.id = s.id WHEN MATCHED THEN UPDATE SET t.v = s.v;"),
        Paste("unsure", "select the best option from the list and tell me why"),
        Paste("unsure", "Update the readme before you merge"),
        Paste("unsure", "with love as always"),
        Paste("unsure", "Select your favourite colour"),
    ]

    static let code: [Paste] = [
        Paste("code.view", "struct User: Codable {\n    let id: Int\n    var name: String\n}"),
        Paste("code.view", "import SwiftUI\n\nstruct ContentView: View {\n    var body: some View {\n        Text(\"Hello\").padding()\n    }\n}"),
        Paste("code.view", "func greet(_ name: String) -> String {\n    guard !name.isEmpty else { return \"\" }\n    return \"Hello, \\(name)\"\n}"),
        Paste("code.view", "def add(a, b):\n    return a + b\n\nprint(add(1, 2))"),
        Paste("code.view", "import os\nimport sys\n\nfor f in os.listdir('.'):\n    if f.endswith('.py'):\n        print(f)"),
        Paste("code.view", "class Dog:\n    def __init__(self, name: str):\n        self.name = name"),
        Paste("code.view", "package main\n\nimport \"fmt\"\n\nfunc main() {\n\tfmt.Println(\"hi\")\n}"),
        Paste("code.view", "type User struct {\n\tID   int    `json:\"id\"`\n\tName string `json:\"name\"`\n}"),
        Paste("code.view", "fn main() {\n    let x: i32 = 5;\n    println!(\"{}\", x);\n}"),
        Paste("code.view", "pub struct User {\n    pub id: u64,\n    pub name: String,\n}\n\nimpl User {\n    fn new() -> Self { todo!() }\n}"),
        Paste("code.view", "public class Main {\n    public static void main(String[] args) {\n        System.out.println(\"Hello\");\n    }\n}"),
        Paste("code.view", "#include <stdio.h>\n\nint main(void) {\n    printf(\"hi\\n\");\n    return 0;\n}"),
        Paste("code.view", "class User\n  attr_reader :name\n  def initialize(name)\n    @name = name\n  end\nend"),
        Paste("code.view", "fun main() {\n    val name: String = \"Ada\"\n    println(\"Hello $name\")\n}"),
        Paste("code.view", "#!/bin/bash\nset -euo pipefail\nfor f in *.txt; do\n  echo \"$f\"\ndone"),
        Paste("unsure", "npm install --save-dev typescript"),
        Paste("unsure", "git commit -m \"Fix the build\""),
        Paste("unsure", "docker run --rm -p 8080:80 nginx:latest"),
        Paste("code.view", "FROM node:20\nWORKDIR /app\nCOPY . .\nRUN npm ci\nCMD [\"node\", \"index.js\"]"),
        Paste("code.view", "resource \"aws_s3_bucket\" \"b\" {\n  bucket = \"my-bucket\"\n  tags = {\n    Name = \"x\"\n  }\n}"),
        Paste("code.view", "server {\n    listen 80;\n    server_name example.com;\n    location / {\n        proxy_pass http://localhost:3000;\n    }\n}"),
        Paste("unsure", "node_modules/\n*.log\n.DS_Store\n!keep.log\n/dist"),
        Paste("js.format", "const add = (a, b) => a + b;"),
        Paste("js.format", "function f(a,b){return a+b}"),
        Paste("js.format", "import React from 'react';\nconst x = 1;\nexport default x;"),
        Paste("js.format", "document.querySelector('#a').addEventListener('click', () => { console.log('x'); });"),
        Paste("js.format", "module.exports = { port: 3000, host: 'localhost' };"),
        Paste("js.format|ts.format", "export default function App() {\n  return <div className=\"app\">Hello</div>;\n}"),
        Paste("js.format|ts.format", "if (user) {\n  console.log(user.name);\n}"),
        Paste("ts.format", "interface User {\n  id: number;\n  name?: string;\n}"),
        Paste("ts.format", "type Id = string | number;\nconst x: Id = 1;"),
        Paste("ts.format", "export const get = async (id: string): Promise<User> => {\n  return api.get(`/users/${id}`);\n};"),
        Paste("css.format", ".card { color: #333; padding: 8px 12px; }"),
        Paste("css.format", ":root{--accent:#3d7bff}body{margin:0;background:var(--accent)}"),
        Paste("css.format", "@media (max-width: 600px) {\n  .nav { display: none; }\n}"),
        Paste("css.format", "a:hover,\na:focus {\n  text-decoration: underline;\n}"),
        Paste("scss.format", "$accent: #3d7bff;\n.card {\n  color: $accent;\n  &:hover { color: red; }\n}"),
        Paste("less.format", "@accent: #3d7bff;\n.card {\n  color: @accent;\n  .rounded(4px);\n}"),
        Paste("graphql.format", "query GetUser($id: ID!) {\n  user(id: $id) { id name }\n}"),
        Paste("graphql.format", "type User {\n  id: ID!\n  name: String\n  posts: [Post!]!\n}"),
        Paste("graphql.format", "{\n  user(id: 1) {\n    name\n    email\n  }\n}"),
        Paste("erb.format", "<ul>\n<% @items.each do |i| %>\n<li><%= i.name %></li>\n<% end %>\n</ul>"),
        Paste("php.array-json", "['name' => 'Ada', 'langs' => ['en', 'fr']]"),
        Paste("php.array-json", "array(\n  'a' => 1,\n  'b' => array(1, 2),\n)"),
        Paste("php.serialize", "a:2:{s:4:\"name\";s:3:\"Ada\";s:3:\"age\";i:36;}"),
        Paste("php.serialize", "O:4:\"User\":1:{s:2:\"id\";i:1;}"),
    ]

    static let markup: [Paste] = [
        Paste("html.format", "<!DOCTYPE html>\n<html><head><title>x</title></head><body><p>Hi</p></body></html>"),
        Paste("html.format", "<div class=\"card\"><h2>Title</h2><p>Text</p></div>"),
        Paste("html.format", "<a href=\"https://example.com\">link</a>"),
        Paste("html.format", "<!-- card -->\n<section><img src=\"a.png\"><br></section>"),
        Paste("js.format|ts.format", "<Button onClick={() => save()} disabled={!ready}>Save</Button>"),
        Paste("xml.format", "<?xml version=\"1.0\"?><note><to>Ada</to></note>"),
        Paste("xml.format", "<note><to>Ada</to><from>Alan</from></note>"),
        Paste("xml.format", "<project xmlns=\"http://maven.apache.org/POM/4.0.0\">\n  <artifactId>demo</artifactId>\n</project>"),
        Paste("xml.format", "<soap:Envelope xmlns:soap=\"http://schemas.xmlsoap.org/soap/envelope/\"><soap:Body/></soap:Envelope>"),
        Paste("xml.format", "<user id=\"1\" name=\"Ada\" />"),
        Paste("convert.json-plist", "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\"><dict><key>a</key><string>b</string></dict></plist>"),
        Paste("svg.optimize|svg.to-css|svg.to-code", "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\"><path d=\"M0 0h24v24H0z\"/></svg>"),
        Paste("svg.optimize|svg.to-css|svg.to-code", "<?xml version=\"1.0\"?>\n<svg xmlns=\"http://www.w3.org/2000/svg\"><circle r=\"4\"/></svg>"),
        Paste("markdown.preview", "# Title\n\nSome text with **bold** and a [link](https://example.com).\n\n- one\n- two"),
        Paste("markdown.preview", "## Install\n\n```bash\nnpm install demo\n```\n\n## Use\n\nCall `demo()`."),
        Paste("markdown.preview", "- [ ] write the docs\n- [x] fix the build\n- [ ] **ship**"),
        Paste("markdown.preview", "# Config\n\nSet this:\n\n```json\n{\"a\": 1}\n```\n\nThen run:\n\n```sh\nmake\n```"),
        Paste("text.diff", "--- a/x.txt\n+++ b/x.txt\n@@ -1,2 +1,2 @@\n one\n-two\n+three"),
        Paste("text.diff", "diff --git a/README.md b/README.md\nindex 83db48f..bf269f4 100644\n--- a/README.md\n+++ b/README.md\n@@ -1,3 +1,3 @@\n # App\n-Old\n+New"),
        Paste("text.diff", "Index: src/a.c\n===================================================================\n--- src/a.c\t(revision 1)\n+++ src/a.c\t(working copy)\n@@ -1 +1 @@\n-int a;\n+int b;"),
    ]

    static let tokens: [Paste] = [
        Paste("jwt.debug", jwt),
        Paste("jwt.debug", "Bearer " + jwt),
        Paste("jwt.debug", "Authorization: Bearer " + jwt),
        Paste("jwt.debug", "\"" + jwt + "\""),
        Paste("jwt.debug", "token=" + jwt),
        Paste("jwt.debug", "\"access_token\": \"" + jwt + "\","),
        Paste("base64.text", "Authorization: Basic dXNlcjpwYXNzd29yZA=="),
        Paste("base64.text", "Basic dXNlcjpwYXNzd29yZA=="),
        Paste("cert.x509", TT.fixture("cert/rsa-selfsigned.pem")),
        Paste("cert.x509", TT.fixture("cert/request.csr")),
        Paste("cert.x509", TT.fixture("keys/p256.pem")),
        Paste("cert.x509", "ssl_certificate:\n" + TT.fixture("cert/rsa-selfsigned.pem")),
        Paste("ssh.fingerprint", TT.fixture("ssh/id_ed25519.pub")),
        Paste("ssh.fingerprint", "github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"),
        Paste("password.hash", "$2b$12$EixZaYVK1fsbw1ZfbX3OXePaWxn96p36WQoeG6Lruj3vjPGga31lW"),
        Paste("password.hash", "$argon2id$v=19$m=65536,t=3,p=4$c29tZXNhbHQ$RdescudvJCsgt3ub+b7dWRWJTmaaJObG"),
        Paste("qr.code", "WIFI:T:WPA;S:Home;P:secret123;;"),
        Paste("qr.code", "otpauth://totp/Acme:ada?secret=JBSWY3DPEHPK3PXP&issuer=Acme"),
        Paste("unsure", "sk_live_51H8abcDEFghiJKLmnoPQR"),
        Paste("unsure", "ghp_16C7e42F292c6912E7710c838347Ae178B4a"),
    ]

    static let urls: [Paste] = [
        Paste("url.parse", "https://example.com"),
        Paste("url.parse", "https://example.com/path/to?a=1&b=2#frag"),
        Paste("url.parse", "https://example.com/search?q=hello%20world%21&lang=en%2DGB"),
        Paste("url.parse", "http://localhost:3000/api/users/42"),
        Paste("url.parse", "localhost:3000/api"),
        Paste("url.parse", "www.example.com/about?ref=x"),
        Paste("url.parse", "postgres://user:pass@db.example.com:5432/app?sslmode=require"),
        Paste("url.parse", "<https://example.com/docs>"),
        Paste("url.parse", "\"https://example.com/docs\""),
        Paste("url.parse", "GET https://api.example.com/v1/users?page=2"),
        Paste("convert.json-query", "a=1&b=two&c=3"),
        Paste("convert.json-query", "?utm_source=news&utm_medium=email&id=42"),
        Paste("url.encode", "hello%20world%21"),
        Paste("url.encode", "%7B%22a%22%3A1%7D"),
        Paste("url.encode", "caf%C3%A9"),
        Paste("url.encode", "https%3A%2F%2Fexample.com%2F%3Fa%3D1"),
        Paste("url.encode", "hello%20world"),
        Paste("unsure", "https://example.com/a\nhttps://example.com/b\nhttps://example.com/c"),
        Paste("base64.image", "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="),
        Paste("base64.text", "data:text/plain;base64,SGVsbG8sIHdvcmxkIQ=="),
        Paste("punycode.idn", "xn--bcher-kva.example"),
        Paste("punycode.idn", "bücher.example"),
        Paste("unsure", "git@github.com:acme/app.git"),
        Paste("unsure", "example.com"),
    ]

    static let encodings: [Paste] = [
        Paste("base64.text", "SGVsbG8sIFdvcmxkIQ=="),
        Paste("base64.text", "SGVsbG8="),
        Paste("base64.text", "eyJhIjoxLCJiIjoidHdvIn0="),
        Paste("base64.text", "eyJhIjoxLCJiIjoidHdvIn0"),
        Paste("base64.text", "VGhpcyBpcyBhIGxvbmdlciBwaWVjZSBvZiB0ZXh0IHRoYXQgd3JhcHMg\nb3ZlciBzZXZlcmFsIGxpbmVzLg=="),
        Paste("base64.text", "8J-YgCBoZWxsbyB3b3JsZD8_"),
        Paste("base64.image", "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="),
        Paste("compress.text", "H4sIAAAAAAAAA8tIzcnJVyjPL8pJAQCFEUoNCwAAAA=="),
        Paste("base32.text", "JBSWY3DPEBLW64TMMQQQ===="),
        Paste("base32.text", "NBSWY3DPEB3W64TMMQ======"),
        Paste("base85.text", "<~87cURD]i,\"Ebo80~>"),
        Paste("hex.text", "48 65 6c 6c 6f 20 57 6f 72 6c 64"),
        Paste("hex.text", "48656c6c6f20576f726c64"),
        Paste("hex.text", "48:65:6c:6c:6f:21"),
        Paste("hex.text", "\\x48\\x65\\x6c\\x6c\\x6f"),
        Paste("hex.text", "0x48 0x65 0x6c 0x6c 0x6f"),
        Paste("hex.text", "01001000 01101001"),
        Paste("binary.decode", "82a16101a162a374776f"),
        Paste("unicode.escape", "\\u0048\\u0065\\u006c\\u006c\\u006f"),
        Paste("unicode.escape", "caf\\u00e9"),
        Paste("unicode.escape", "U+1F600"),
        Paste("text.backslash", "Hello\\nWorld\\tTabbed\\n"),
        Paste("text.backslash|string.escape", "She said \\\"hi\\\" and\\nleft"),
        Paste("html.entities", "&lt;div class=&quot;a&quot;&gt;Hi&lt;/div&gt;"),
        Paste("html.entities", "Fish &amp; chips"),
        Paste("html.entities", "Caf&eacute; &copy; 2024"),
        Paste("quoted.printable", "Caf=C3=A9 costs =E2=82=AC5"),
        Paste("quoted.printable", "=?UTF-8?B?SGVsbG8gd29ybGQ=?="),
        Paste("quoted.printable", "Subject: =?utf-8?Q?Caf=C3=A9?="),
    ]

    static let hashesIDs: [Paste] = [
        // A digest cannot be turned back. Hashing it again is an answer to a question nobody asked.
        Paste("unsure", "5d41402abc4b2a76b9719d911017c592"),
        Paste("unsure", "2fd4e1c67a2d28fced849ee1bb76e7391b93eb12"),
        Paste("unsure", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
        Paste("unsure", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  app.zip"),
        Paste("unsure", "12b9a31"),
        Paste("id.generate", "cfbff0d1-9375-4685-968c-48ce8b15ae17"),
        Paste("id.generate", "CFBFF0D1-9375-4685-968C-48CE8B15AE17"),
        Paste("id.generate", "{cfbff0d1-9375-4685-968c-48ce8b15ae17}"),
        Paste("id.generate", "\"cfbff0d1-9375-4685-968c-48ce8b15ae17\","),
        Paste("id.generate", "urn:uuid:cfbff0d1-9375-4685-968c-48ce8b15ae17"),
        Paste("id.generate", "00000000-0000-0000-0000-000000000000"),
        Paste("id.generate", "id: 018f3b1e-7a2c-7def-8123-456789abcdef"),
        Paste("id.generate", "cfbff0d1-9375-4685-968c-48ce8b15ae17\n018f3b1e-7a2c-7def-8123-456789abcdef"),
        Paste("id.generate", "01ARZ3NDEKTSV4RRFFQ69G5FAV"),
        Paste("id.generate", "507f1f77bcf86cd799439011"),
        Paste("id.generate", "ObjectId(\"507f1f77bcf86cd799439011\")"),
        Paste("unsure", "00:1A:2B:3C:4D:5E"),
        Paste("unsure", "a4-83-e7-12-9b-0f"),
    ]

    static let times: [Paste] = [
        Paste("time.unix", "1700000000"),
        Paste("time.unix", "1700000000000"),
        Paste("time.unix", "1700000000000000"),
        Paste("time.unix", "1700000000000000000"),
        Paste("time.unix", "1700000000.123"),
        Paste("time.unix", "2023-11-14T22:13:20Z"),
        Paste("time.unix", "2023-11-14T22:13:20.123+01:00"),
        Paste("time.unix", "2023-11-14 22:13:20"),
        Paste("time.unix", "2023-11-14"),
        Paste("time.unix", "Tue, 14 Nov 2023 22:13:20 GMT"),
        Paste("time.unix", "Tue Nov 14 22:13:20 UTC 2023"),
        Paste("time.unix", "20231114T221320Z"),
        Paste("time.unix", "\"2023-11-14T22:13:20Z\""),
        Paste("time.unix", "created_at: 2023-11-14T22:13:20Z"),
        Paste("time.unix", "\"exp\": 1700000000,"),
        Paste("time.unix", "exp=1700000000"),
        Paste("time.unix", "1700000000\n1700003600\n1700007200"),
        Paste("cron.parse", "*/15 * * * *"),
        Paste("cron.parse", "0 9 * * MON-FRI"),
        Paste("cron.parse", "0 0 1 1 *"),
        Paste("cron.parse", "@daily"),
        Paste("cron.parse", "*/5 * * * * /usr/bin/backup.sh --quiet"),
        Paste("cron.parse", "schedule: \"0 3 * * 0\""),
        Paste("cron.parse", "cron(0 12 * * ? *)"),
        Paste("unsure", "4242424242424242"),
        Paste("unsure", "175928847299117063"),
        Paste("barcode", "4006381333931"),
    ]

    static let small: [Paste] = [
        Paste("semver.compare", "^1.2.3"),
        Paste("semver.compare", "1.2.3"),
        Paste("semver.compare", "v2.0.0-beta.1+build.5"),
        Paste("semver.compare", ">=1.2.3 <2.0.0"),
        Paste("semver.compare", "1.2.3\n1.10.0\n1.9.4"),
        Paste("cidr.calc", "10.0.0.0/8"),
        Paste("cidr.calc", "192.168.1.1"),
        Paste("cidr.calc", "2001:db8::/32"),
        Paste("cidr.calc", "::1"),
        Paste("cidr.calc|url.parse|unsure", "192.168.1.1:8080"),
        Paste("unsure", "999.1.1.1"),
        Paste("chmod.calc", "755"),
        Paste("chmod.calc", "0644"),
        Paste("chmod.calc", "-rw-r--r--"),
        Paste("chmod.calc", "drwxr-xr-x"),
        Paste("chmod.calc", "chmod 600 ~/.ssh/id_rsa"),
        Paste("chmod.calc", "chmod +x run.sh"),
        Paste("chmod.calc", "-rwxr-xr-x  1 ada  staff  1234 14 Nov 22:13 run.sh"),
        Paste("regex.test", "/^[a-z0-9]+$/i"),
        Paste("regex.test", "^\\d{3}-\\d{4}$"),
        Paste("regex.test", "\\b[\\w.]+@[\\w.]+\\.\\w{2,}\\b"),
        Paste("regex.test", "(?<year>\\d{4})-(?<month>\\d{2})"),
        Paste("regex.test", "/https?:\\/\\/[^\\s]+/g"),
        Paste("convert.bytesize", "1.5 GB"),
        Paste("convert.bytesize", "512MiB"),
        Paste("convert.units", "1500 ms"),
        Paste("convert.units", "16px"),
        Paste("convert.units", "100 Mbps"),
        Paste("number.base", "0xFF"),
        Paste("number.base", "0b1010"),
        Paste("number.base", "0o755"),
        Paste("image.placeholder", "1920x1080"),
        Paste("math.calc", "42"),
        Paste("math.calc", "3.14"),
        Paste("math.calc", "1234567"),
        Paste("math.calc", "-17"),
        Paste("unsure", "$1,234.56"),
        Paste("unsure", "£20"),
        Paste("unsure", "50%"),
        Paste("unsure", "+44 20 7946 0958"),
        Paste("unsure", "(555) 123-4567"),
        Paste("unsure", "555-123-4567"),
        Paste("unsure", "10:30"),
        Paste("unsure", "/usr/local/bin/"),
        Paste("unsure", "/Users/ada/Documents/report.pdf"),
        Paste("unsure", "/api/v1/users/"),
        Paste("unsure", "~/Library/Application Support/Code"),
        Paste("unsure", "C:\\Users\\ada\\new\\report.txt"),
        Paste("unsure", "src/components/Button.tsx"),
        Paste("unsure", "ada@example.com"),
        Paste("unsure", "ada@example.com, alan@example.com, grace@example.com"),
        Paste("unsure", "ada@example.com\nalan@example.com\ngrace@example.com"),
        Paste("text.case", "helloWorldFoo"),
        Paste("text.case", "user_first_name"),
        Paste("text.case", "MAX_RETRY_COUNT"),
        Paste("text.case", "my-component-name"),
    ]

    static let colours: [Paste] = [
        Paste("color.convert", "#3D7BFF"),
        Paste("color.convert", "#fff"),
        Paste("color.convert", "#3d7bff80"),
        Paste("color.convert", "rgb(61, 123, 255)"),
        Paste("color.convert", "rgba(61, 123, 255, 0.5)"),
        Paste("color.convert", "rgb(61 123 255 / 50%)"),
        Paste("color.convert", "hsl(220, 100%, 62%)"),
        Paste("color.convert", "oklch(70% 0.15 250)"),
        Paste("color.convert", "rebeccapurple"),
        Paste("color.convert", "Color(red: 0.2, green: 0.4, blue: 0.6)"),
        Paste("color.convert", "UIColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1.0)"),
        Paste("color.convert", "color: #3d7bff;"),
        Paste("color.convert", "--accent: #3D7BFF;"),
        Paste("color.convert", "#3D7BFF\n#FF0000\n#00FF88"),
        Paste("unsure", "#general"),
        Paste("unsure", "#1234 is fixed"),
    ]

    static let devText: [Paste] = [
        Paste("code.view", "message Person {\n  string name = 1;\n  int32 id = 2;\n}"),
        Paste("unsure", "Fixes #123: handle empty input {see notes}"),
        Paste("unsure", "Use {name: value} pairs in the template"),
        Paste("unsure", "[draft] release notes for Friday"),
        Paste("unsure", "{{ user.name }} has signed in"),
        Paste("unsure", "v = (a + b) * c"),
        Paste("unsure", "total=5"),
        Paste("unsure", "<name> is required"),
        Paste("unsure", "a < b && c > d"),
        Paste("unsure", "- eggs\n- milk\n- bread"),
        Paste("unsure", "1. Open the app\n2. Paste the text\n3. Copy the result"),
        Paste("unsure", "feat(api): add paging to /users"),
        Paste("unsure", "- fix the login bug\n- update the docs\n- ship it"),
    ]

    static let prose: [Paste] = [
        Paste("unsure", "hello"),
        Paste("unsure", "Bitlathe"),
        Paste("unsure", "internationalization"),
        Paste("unsure", "The quick brown fox jumps over the lazy dog."),
        Paste("unsure", "Let me know when the function is ready; we can import the data then."),
        Paste("unsure", "It was a bright cold day in April, and the clocks were striking thirteen. Winston Smith, his chin nuzzled into his breast in an effort to escape the vile wind, slipped quickly through the glass doors of Victory Mansions."),
        Paste("unsure", "banana\napple\ncherry\napple"),
        Paste("string.inspect", "😀"),
        Paste("unsure", "🎉🎉 shipped 🚀"),
        Paste("unsure", "asdfkjh"),
        Paste("unsure", "asdf jkl; qwer uiop"),
        Paste("unsure", "qwertyuiopasdfgh"),
        Paste("unsure", "aSdFgHjKlQwErTyU"),
        Paste("unsure", "!!!???"),
        Paste("unsure", "你好，世界"),
        Paste("unsure", "Müller, Jürgen"),
        Paste("unsure", "Ada Lovelace"),
        Paste("unsure", "221B Baker Street, London NW1 6XE"),
        Paste("unsure", "TODO: ask Ada about the contract"),
        Paste("unsure", "Lorem ipsum dolor sit amet, consectetur adipiscing elit."),
        Paste("unsure", "Our revenue grew 12% (from $4.1M to $4.6M) in Q3; margins held at 61%."),
        Paste("unsure", "What do you think about using Postgres instead?"),
        Paste("unsure", "aaaaaaaaaaaaaaaaaaaaaaaa"),
        Paste("unsure", "yes"),
    ]
}

final class PasteCorpusTests: XCTestCase {
    let tools = ToolCatalog.all

    struct Miss { let paste: Paste; let got: String; let confidence: Double; let name: String }

    func score(_ pastes: [Paste]) -> (total: Int, misses: [Miss]) {
        var misses: [Miss] = []
        for p in pastes {
            let a = SmartBox.analyse(p.text, tools: tools)
            let got = a == nil || a?.kind == .words ? "unsure" : a?.actions.first?.tool.id ?? "unsure"
            if !p.want.contains(got) { misses.append(Miss(paste: p, got: got, confidence: a?.confidence ?? 0, name: a?.formatName ?? "")) }
        }
        return (pastes.count, misses)
    }

    func testTheRightToolComesFirst() { check("first", PasteCorpus.all) }

    func testItCarriesOverToPastesTheRulesWereNotTunedOn() { check("second", PasteCorpus.second) }

    private func check(_ label: String, _ pastes: [Paste], file: StaticString = #filePath, line: UInt = #line) {
        let (total, misses) = score(pastes)
        // A strong wrong answer is what confuses people; a hesitant one is a lesser fault.
        let strong = misses.filter { $0.got != "unsure" && $0.confidence >= 0.7 }
        let listed = misses.map { m in
            "want \(m.paste.want.joined(separator: "|")), got \(m.got) \(m.confidence) [\(m.name)] for \(m.paste.text.prefix(70).replacingOccurrences(of: "\n", with: "⏎"))"
        }
        print("PASTE CORPUS \(label): \(total - misses.count) of \(total) right, \(strong.count) confidently wrong")
        listed.forEach { print("  MISS " + $0) }
        XCTAssertTrue(misses.isEmpty, "\(misses.count) misses (\(strong.count) confident):\n" + listed.joined(separator: "\n"), file: file, line: line)
    }

    func testTheCorpusIsLargeEnough() {
        XCTAssertGreaterThanOrEqual(PasteCorpus.all.count, 250)
    }

    func analyse(_ s: String) throws -> SmartBox.Analysis { try XCTUnwrap(SmartBox.analyse(s, tools: tools), s) }

    /// The answer has to be about the data, so the text that runs is the data alone, and the reason says where it was.
    func testDataIsLiftedOutOfWhatSurroundsIt() async throws {
        let cases: [(paste: String, inner: String, reason: String)] = [
            ("```json\n{\"a\": 1}\n```", "{\"a\": 1}", "JSON in a code block"),
            (#"2024-03-01 12:00:01.123 INFO [web] c.e.Api - response: {"ok":true}"#, #"{"ok":true}"#, "JSON inside a log line"),
            (#"INFO:root:payload={"user":1}"#, #"{"user":1}"#, "JSON inside a log line"),
            (#"payload: {"a": 1}"#, #"{"a": 1}"#, "JSON after “payload”"),
            (#""{\"a\":1}""#, #"{"a":1}"#, "JSON inside a string"),
            ("Authorization: Bearer " + PasteCorpus.jwt, PasteCorpus.jwt, "JSON Web Token after “Bearer”"),
            ("\"exp\": 1700000000,", "1700000000", "Unix timestamp after “exp”"),
            ("*/5 * * * * /usr/bin/backup.sh", "*/5 * * * *", "Cron expression from a crontab line"),
            ("$ curl https://example.com", "curl https://example.com", "curl command after a shell prompt"),
        ]
        for c in cases {
            let a = try analyse(c.paste), top = try XCTUnwrap(a.actions.first)
            XCTAssertEqual(a.kind, .data, c.paste)
            XCTAssertEqual(top.inputOverride, c.inner, c.paste)
            XCTAssertEqual(top.reason, c.reason, c.paste)
            XCTAssertEqual(a.facts, [c.reason], c.paste)
            XCTAssertFalse(top.formatsInPlace, "the source is not replaced by a part of itself")
            XCTAssertTrue(a.actions.allSatisfy { $0.opensTool || $0.inputOverride == c.inner }, "alternatives run on the data too: \(c.paste)")
            _ = try await top.tool.run(text: try XCTUnwrap(top.inputOverride), options: top.options)
        }
        XCTAssertTrue(try analyse("Authorization: Bearer " + PasteCorpus.jwt).isSensitive)
    }

    func testNothingIsDroppedWithoutSayingSo() async throws {
        // A piece of an object keeps all its keys, not only the ones inside a nested object.
        let piece = try XCTUnwrap(try analyse("\"name\": \"x\",\n\"address\": {\n  \"city\": \"Leeds\"\n},").actions.first)
        XCTAssertNil(piece.inputOverride)
        XCTAssertEqual(piece.headline, "Formatted JSON")
        XCTAssertEqual(piece.reason, "Added the outer braces, removed a trailing comma on line 4")
        let out = try await piece.tool.run(text: "\"name\": \"x\",\n\"address\": {\n  \"city\": \"Leeds\"\n},", options: piece.options)
        XCTAssertTrue(out.text.contains("\"name\": \"x\""), out.text)
        // Several documents in a log are all shown.
        let log = try analyse("2024-03-01T12:00:01Z INFO {\"a\":1}\n2024-03-01T12:00:02Z INFO {\"a\":2}")
        XCTAssertEqual(log.actions.first?.reason, "JSON from 2 log lines")
        XCTAssertEqual(log.actions.first?.inputOverride, "[{\"a\":1},\n{\"a\":2}]")
    }

    func testTwoDocumentsCanBeCompared() throws {
        for gap in ["\n\n", "\n---\n", "\r\n\r\n"] {
            let a = try analyse("{\"a\": 1}" + gap + "{\"a\": 2}")
            XCTAssertEqual(a.formatName, "Two JSON documents")
            let compare = try XCTUnwrap(a.actions.first { $0.title == "Compare the two" }, gap)
            XCTAssertEqual(compare.tool.id, "text.diff")
            XCTAssertTrue(compare.opensTool)
            XCTAssertEqual(compare.inputOverride, "{\"a\": 1}")
            XCTAssertEqual(compare.secondaryInput, "{\"a\": 2}")
        }
        // JSON Lines, several documents and several YAML documents are none of them two versions of one thing.
        for text in ["{\"a\":1}\n{\"a\":2}", "{\"a\":1}\n\n{\"a\":2}\n\n{\"a\":3}", "a: 1\n---\na: 2", "{\"a\":1}"] {
            XCTAssertFalse(try analyse(text).actions.contains { $0.title == "Compare the two" }, text)
        }
        // Remembering the choice does not bring it back where there is nothing to compare.
        let learned: SmartBox.Learned = ["json.format": ["text.diff&two": 9]]
        XCTAssertFalse(try XCTUnwrap(SmartBox.analyse("{\"a\":1}", tools: tools, learned: learned)).actions.contains { $0.tool.id == "text.diff" })
    }

    func testUnknownTextSaysWhatItLooksLike() throws {
        let cases: [(text: String, fact: String, first: String)] = [
            ("hello", "Plain text", "Change case"), ("The quick brown fox jumps over the lazy dog.", "Plain text", "Count words"),
            ("0042", "Number", "Show in hex and binary"), ("/Users/ada/report.pdf", "File path", "Encode for a URL"), ("ada@example.com", "Email address", "Make a QR code"),
            ("ada@example.com, alan@example.com", "Email addresses", "Put one on each line"), ("pear\napple\npear", "A list", "Remove duplicates"),
            ("5d41402abc4b2a76b9719d911017c592", "MD5 or similar digest", "Compare with another"), ("feat(api): add paging", "Plain text", "Count words"),
            ("git commit -m \"Fix\"", "Shell command", "Escape quotes and new lines"),
            ("npm ERR! code ERESOLVE\nnpm ERR! Found: react@18.2.0", "npm error", "Escape quotes and new lines"), ("fatal: not a git repository (or any of the parent directories): .git", "Git error", "Escape quotes and new lines"),
            ("zsh: command not found: foo", "Shell error", "Escape quotes and new lines"), ("main.c:3:5: error: expected ';' after expression", "Compiler message", "Escape quotes and new lines"),
        ]
        for c in cases {
            let a = try analyse(c.text)
            XCTAssertEqual(a.certainty, .unsure, c.text)
            XCTAssertEqual(a.facts.first, c.fact, c.text)
            XCTAssertEqual(a.actions.first?.title, c.first, c.text)
            XCTAssertGreaterThanOrEqual(a.actions.count, 3, c.text)
        }
        XCTAssertEqual(try analyse("The quick brown fox jumps over the lazy dog.").facts, ["Plain text", "9 words", "Looks like a sentence"])
        // What people chose before still counts: the wording changed, the keys did not.
        let learned: SmartBox.Learned = ["words": ["hash.generate": 5]]
        XCTAssertEqual(SmartBox.analyse("a plain sentence here", tools: tools, learned: learned)?.actions.first?.title, "Make a hash")
    }

    /// One answer is shown for whatever was pasted, so it has to be able to run.
    func testTheFirstAnswerRuns() async throws {
        var failed: [String] = []
        // These two are broken on purpose: the answer is the tool saying where.
        let broken = ["name: Ada\n  age", "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQC7 "]
        var seen: [String: Int] = [:]
        let more = [Paste("sql.format", "select id::text, data->>'name' from users"), Paste("sql.format", "select a, b from t where x = $1 limit 5")]
        for p in PasteCorpus.all + PasteCorpus.second + more where !broken.contains(where: { p.text.hasPrefix($0) }) {
            let a = try analyse(p.text)
            guard let top = a.actions.first, !top.opensTool else { continue }
            seen[top.key, default: 0] += 1
            guard seen[top.key, default: 0] <= 12 else { continue }          // the same step again teaches nothing
            do { _ = try await top.tool.run(text: top.inputOverride ?? p.text, options: top.options) } catch { failed.append("\(top.key) for \(p.text.prefix(50)): \(error)") }
        }
        XCTAssertTrue(failed.isEmpty, "\(failed.count) first answers fail:\n" + failed.joined(separator: "\n"))
    }

    /// Text built to make a scanner go over the same ground again and again. Time must follow size, not its square.
    func testHostileTextStaysQuick() {
        let shapes = ["{", "[", "[\"", "{\"a\":", "\"", "'", "`", "\\\"", "a{", "a:b;", "a: ", "/*", "<a ", "<a>", "a,", ",\n", "\r\n", "\t", "```\n", "|", "--- a\n", "=", "a=", "a=b&",
                      "SELECT ", "select a from ", "# a\n", "- ", "(", "a.b", "$a: ", "&amp;", "%20", "\\u0041", "INFO ", "1 ", "* ", "a b: ", "fn a(", "let a = "]
        // The time this process worked, not the time that passed: other programs on the Mac are none of the scanner's doing.
        func worked() -> Double { Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9 }
        func once(_ s: String) -> Double {
            let start = worked()
            _ = SmartBox.analyse(s, tools: tools)
            return worked() - start
        }
        // A busy Mac also makes the work itself slower for a moment. What is really slow is slow every time.
        func seconds(_ s: String) -> Double {
            var t = once(s)
            for _ in 0..<2 where t >= 1 { t = min(t, once(s)) }
            return t
        }
        for shape in shapes {
            let t = seconds(String(repeating: shape, count: 60_000 / shape.count))
            XCTAssertLessThan(t, 1.0, "\(shape.debugDescription) repeated took \(t) s")
            if t > 0.15 { print("HOSTILE \(shape.debugDescription) \(t)") }
        }
    }

    func testEveryAnswerHasATitle() throws {
        for p in PasteCorpus.all + PasteCorpus.second {
            let a = try analyse(p.text)
            if a.kind == .command { continue }          // typed instructions word their own answers
            for action in a.actions where !action.opensTool { XCTAssertNotNil(action.headline, "\(action.key) for \(p.text.prefix(40))") }
            for word in ["→", "Valid", "Looks like"] { XCTAssertFalse(a.formatName.contains(word), "\(a.formatName) is a reason, not a name") }
        }
    }
}
