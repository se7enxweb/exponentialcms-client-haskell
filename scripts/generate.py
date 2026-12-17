#!/usr/bin/env python3
"""Generates the Haskell client from the kernel's core contract.

Reads schema/exponential-core.openapi.json (OpenAPI 3.1) and writes src/ExponentialCMS/Models.hs (a record or a sum
type for every schema, with aeson instances: Generic deriving for the records, with a field-label table) and
src/ExponentialCMS/API.hs (a function for every operation, a record of its optional parameters, and the schema hash).
Never edit those files: change this generator and run scripts/generate.sh.

A construct of the contract this generator does not know is an error, never a guess: when the kernel's contract
starts using one, CI fails here and the generator learns it in the same pull request.
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCHEMA = ROOT / "schema" / "exponential-core.openapi.json"
MODELS_HS = ROOT / "src" / "ExponentialCMS" / "Models.hs"
API_HS = ROOT / "src" / "ExponentialCMS" / "API.hs"
DOC_KEYS = {"description", "format", "minimum", "maximum", "deprecated", "example", "examples", "title", "default"}
KEYWORDS = {"case", "class", "data", "default", "deriving", "do", "else", "foreign", "if", "import", "in", "infix",
            "infixl", "infixr", "instance", "let", "module", "newtype", "of", "then", "type", "where", "forall",
            "mdo", "rec", "proc", "pattern", "family", "role", "client", "params", "perform", "value"}
FORMATS = {None, "date-time", "uri", "email", "int32", "int64", "double", "float"}


def fail(message):
    print(f"FAIL {message}", file=sys.stderr)
    sys.exit(1)


def words(name):
    text = re.sub(r"[^A-Za-z0-9]+", " ", str(name))
    text = re.sub(r"([a-z0-9])([A-Z])", r"\1 \2", text)
    text = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1 \2", text)
    return [w.lower() for w in text.split()]


def pascal(name):
    result = "".join(w[:1].upper() + w[1:] for w in words(name))
    if not result or not result[0].isalpha():
        fail(f"no Haskell name for {name!r}")
    return result


def camel(name):
    p = pascal(name)
    return p[:1].lower() + p[1:]


def var(name):
    v = camel(name)
    return v + "'" if v in KEYWORDS else v


def doc(text, indent="", marker="|", raw=False):
    """A Haddock comment. The contract's own text has every markup character escaped, so it reads as written;
    raw text (the generator's own, with its 'links') is taken as it is."""
    if not text:
        return []
    text = " ".join(str(text).split())
    if not raw:
        text = re.sub(r"([\\/'`\"@<>$#*])", r"\\\1", text)
    lines, line = [], ""
    for word in text.split(" "):
        if line and len(line) + len(word) > 100:
            lines.append(line)
            line = word
        else:
            line = f"{line} {word}" if line else word
    lines.append(line)
    out = [f"{indent}-- {marker} {lines[0]}" if marker else f"{indent}-- {lines[0]}"]
    out += [f"{indent}-- {line}" for line in lines[1:]]
    return out


def escape_path(path):
    return path.replace("/", "\\/")


def hs_string(text):
    return json.dumps(text, ensure_ascii=False)


def check_keys(schema, allowed, where):
    unknown = {k for k in set(schema) - allowed - DOC_KEYS if not k.startswith("x-")}
    if unknown:
        fail(f"{where}: the generator does not know {sorted(unknown)}")


class Contract:
    def __init__(self, document):
        self.document = document
        self.types = {}  # name -> ("record", fields, description) | ("enum", values, description) | ("alias", ir, description)
        self.order = []
        self.param_enums = {}  # name -> (values, description)
        components = document.get("components", {})
        check_keys(components, {"schemas", "parameters", "responses", "headers", "securitySchemes"}, "components")
        self.schemas = components.get("schemas", {})
        self.parameters = components.get("parameters", {})
        self.responses = components.get("responses", {})
        for name, schema in self.schemas.items():
            self.component(name, schema)
        self.operations = []
        for path, item in document["paths"].items():
            for method, op in item.items():
                if method not in {"get", "post", "put", "patch", "delete", "head", "options"}:
                    fail(f"{path}: the generator does not know the path item key {method}")
                self.operations.append(self.operation(path, method, op))

    def register(self, name, entry):
        if name in self.types:
            fail(f"two types are named {name}")
        self.types[name] = entry
        self.order.append(name)

    def ref_name(self, ref):
        prefix = "#/components/schemas/"
        if not ref.startswith(prefix) or ref[len(prefix):] not in self.schemas:
            fail(f"unknown $ref {ref}")
        return pascal(ref[len(prefix):])

    def component(self, name, schema):
        tname = pascal(name)
        if "allOf" in schema:
            check_keys(schema, {"allOf"}, name)
            parts = schema["allOf"]
            if len(parts) != 1 or set(parts[0]) != {"$ref"}:
                fail(f"{name}: allOf is supported with one $ref only")
            self.register(tname, ("alias", ("ref", self.ref_name(parts[0]["$ref"])), schema.get("description")))
            return
        ir = self.parse(schema, tname, None)
        if ir not in (("ref", tname),):
            self.register(tname, ("alias", ir, schema.get("description")))

    def parse(self, schema, context, prop):
        """The type of a schema: ("prim", hs) | ("list", ir) | ("maybe", ir) | ("ref", name) | ("object",)."""
        where = f"{context}.{prop}" if prop else context
        if not isinstance(schema, dict):
            fail(f"{where}: a schema must be an object")
        if "$ref" in schema:
            check_keys(schema, {"$ref"}, where)
            return ("ref", self.ref_name(schema["$ref"]))
        if "oneOf" in schema:
            check_keys(schema, {"oneOf"}, where)
            options = schema["oneOf"]
            others = [o for o in options if o != {"type": "null"}]
            if len(options) != 2 or len(others) != 1:
                fail(f"{where}: oneOf is supported as one schema or null only")
            return self.nullable(self.parse(others[0], context, prop))
        kind = schema.get("type")
        nullable = False
        if isinstance(kind, list):
            kinds = [k for k in kind if k != "null"]
            nullable = len(kinds) != len(kind)
            if len(kinds) != 1:
                fail(f"{where}: a union of types {kind} is not supported")
            kind = kinds[0]
        if schema.get("format") not in FORMATS:
            fail(f"{where}: the format {schema.get('format')!r} is not known")
        if "enum" in schema:
            check_keys(schema, {"type", "enum"}, where)
            values = [v for v in schema["enum"] if v is not None]
            if kind != "string" or not all(isinstance(v, str) for v in values):
                fail(f"{where}: only string enums are supported")
            name = context + (pascal(prop) if prop else "")
            if prop is None and name in self.types:
                fail(f"two types are named {name}")
            self.register(name, ("enum", values, schema.get("description")))
            ir = ("ref", name)
        elif kind == "object":
            check_keys(schema, {"type", "properties", "required", "additionalProperties"}, where)
            if "properties" in schema:
                if schema.get("additionalProperties") not in (None, False):
                    fail(f"{where}: properties with additionalProperties are not supported")
                name = context + (pascal(prop) if prop else "")
                required = set(schema.get("required", []))
                unknown = required - set(schema["properties"])
                if unknown:
                    fail(f"{where}: required names unknown properties {sorted(unknown)}")
                fields = []
                for pname, pschema in schema["properties"].items():
                    pir = self.parse(pschema, name, pname)
                    if pname not in required:
                        pir = self.nullable(pir)
                    description = pschema.get("description") if isinstance(pschema, dict) else None
                    fields.append((pname, pir, description))
                self.register(name, ("record", fields, schema.get("description")))
                ir = ("ref", name)
            else:
                if schema.get("additionalProperties") not in (None, True):
                    fail(f"{where}: typed additionalProperties are not supported")
                ir = ("object",)
        elif kind == "array":
            check_keys(schema, {"type", "items"}, where)
            if "items" not in schema:
                fail(f"{where}: an array needs items")
            ir = ("list", self.parse(schema["items"], context, prop))
        elif kind == "string":
            check_keys(schema, {"type"}, where)
            ir = ("prim", "UTCTime" if schema.get("format") == "date-time" else "Text")
        elif kind == "integer":
            check_keys(schema, {"type"}, where)
            ir = ("prim", "Int")
        elif kind == "number":
            check_keys(schema, {"type"}, where)
            ir = ("prim", "Double")
        elif kind == "boolean":
            check_keys(schema, {"type"}, where)
            ir = ("prim", "Bool")
        else:
            fail(f"{where}: the type {kind!r} is not supported")
        return self.nullable(ir) if nullable else ir

    @staticmethod
    def nullable(ir):
        return ir if ir[0] == "maybe" else ("maybe", ir)

    def parameter(self, raw, where):
        if "$ref" in raw:
            prefix = "#/components/parameters/"
            ref = raw["$ref"]
            if not ref.startswith(prefix) or ref[len(prefix):] not in self.parameters:
                fail(f"{where}: unknown parameter {ref}")
            return ref[len(prefix):], self.parameters[ref[len(prefix):]]
        return None, raw

    def operation(self, path, method, op):
        where = f"{method.upper()} {path}"
        check_keys(op, {"operationId", "summary", "tags", "parameters", "responses", "security"}, where)
        if "operationId" not in op:
            fail(f"{where}: no operationId")
        name = op["operationId"]
        params = []
        for raw in op.get("parameters", []):
            component, p = self.parameter(raw, where)
            check_keys(p, {"name", "in", "required", "schema"}, f"{where} parameter")
            location = p["in"]
            if location not in ("path", "query", "header"):
                fail(f"{where}: parameters in {location} are not supported")
            schema = p.get("schema", {})
            if "enum" in schema:
                ename = pascal(component) if component else pascal(name) + pascal(p["name"])
                values = schema["enum"]
                if ename in self.param_enums and self.param_enums[ename][0] != values:
                    fail(f"{where}: two parameter enums are named {ename}")
                if ename in self.types:
                    fail(f"{where}: the parameter enum {ename} has the name of a schema")
                self.param_enums[ename] = (values, p.get("description"))
                ir = ("penum", ename)
            else:
                check_keys(schema, {"type"}, f"{where} parameter {p['name']}")
                kind = schema.get("type")
                if kind not in ("string", "integer", "boolean"):
                    fail(f"{where}: parameter {p['name']} of type {kind!r} is not supported")
                ir = ("prim", {"string": "Text", "integer": "Int", "boolean": "Bool"}[kind])
            required = bool(p.get("required")) or location == "path"
            params.append({"name": p["name"], "in": location, "required": required, "ir": ir,
                           "description": p.get("description")})
        responses = op.get("responses", {})
        ok = [code for code in responses if code.startswith("2")]
        if ok != ["200"]:
            fail(f"{where}: exactly one 2xx answer, 200, is supported (found {ok})")
        answer = responses["200"]
        check_keys(answer, {"headers", "content"}, f"{where} 200")
        content = answer.get("content", {})
        if set(content) != {"application/json"}:
            fail(f"{where}: the 200 answer must be application/json")
        result = self.parse(content["application/json"]["schema"], pascal(name) + "Result", None)
        for code, response in responses.items():
            if not (code.isdigit() and len(code) == 3):
                fail(f"{where}: the answer {code} is not supported")
        segments = []
        for segment in path.strip("/").split("/"):
            m = re.fullmatch(r"\{([^}]+)\}", segment)
            if m:
                if not any(p["name"] == m.group(1) and p["in"] == "path" for p in params):
                    fail(f"{where}: no path parameter {m.group(1)}")
                segments.append(("param", m.group(1)))
            elif "{" in segment:
                fail(f"{where}: a segment with text around a parameter is not supported")
            else:
                segments.append(("text", segment))
        names = {p["name"] for p in params}
        return {"id": name, "method": method.upper(), "path": path, "segments": segments, "params": params,
                "result": result, "summary": op.get("summary") or op.get("description"),
                "language": "lang" in names, "image_aliases": "imageAliases" in names}


def hs_type(ir, top=True):
    kind = ir[0]
    if kind == "prim":
        return ir[1]
    if kind == "ref":
        return ir[1]
    if kind == "penum":
        return ir[1]
    if kind == "object":
        return "Object"
    if kind == "list":
        return f"[{hs_type(ir[1])}]"
    if kind == "maybe":
        inner = hs_type(ir[1], top=False)
        text = f"Maybe {inner}"
        return text if top else f"({text})"
    fail(f"no Haskell type for {ir}")


def strict(ir):
    text = hs_type(ir)
    return f"!({text})" if " " in text else f"!{text}"


def models(contract, hash_):
    exports, body = [], []
    for name in contract.order:
        entry = contract.types[name]
        if entry[0] == "alias":
            exports.append(name)
            body += doc(entry[2]) + [f"type {name} = {hs_type(entry[1])}", ""]
        elif entry[0] == "enum":
            values, description = entry[1], entry[2]
            exports += [f"{name} (..)", f"{camel(name)}ToText", f"{camel(name)}FromText"]
            cons = [(name + pascal(v), v) for v in values]
            if len({c for c, _ in cons}) != len(cons):
                fail(f"{name}: two values give one constructor")
            body += doc(description or f"The values of {name}.")
            body.append(f"data {name}")
            for i, (c, v) in enumerate(cons):
                body.append(f"  {'=' if i == 0 else '|'} {c}")
                body += doc(hs_string(v), "    ", "^")
            body.append(f"  | {name}Unknown !Text")
            body += doc("A value this client does not know yet, as the installation sent it.", "    ", "^")
            body += ["  deriving (Show, Eq, Ord, Generic)", ""]
            body += doc(f"The value of '{name}' as the API writes it.", raw=True)
            body.append(f"{camel(name)}ToText :: {name} -> Text")
            body += [f"{camel(name)}ToText {c} = {hs_string(v)}" for c, v in cons]
            body += [f"{camel(name)}ToText ({name}Unknown other) = other", ""]
            body += doc(f"'{name}' from the value as the API writes it.", raw=True)
            body.append(f"{camel(name)}FromText :: Text -> {name}")
            body += [f"{camel(name)}FromText {hs_string(v)} = {c}" for c, v in cons]
            body += [f"{camel(name)}FromText other = {name}Unknown other", ""]
            body += [f"instance FromJSON {name} where",
                     f"  parseJSON = withText {hs_string(name)} (pure . {camel(name)}FromText)", "",
                     f"instance ToJSON {name} where",
                     f"  toJSON = String . {camel(name)}ToText", ""]
        else:
            fields, description = entry[1], entry[2]
            exports.append(f"{name} (..)")
            prefix = camel(name)
            body += doc(description or f"The schema {name} of the contract.")
            body.append(f"data {name} = {name}")
            table = []
            for i, (pname, pir, pdesc) in enumerate(fields):
                fname = prefix + pascal(pname)
                table.append((fname, pname))
                body.append(f"  {'{' if i == 0 else ','} {fname} :: {strict(pir)}")
                body += doc(pdesc or f"The JSON property {pname}.", "    ", "^")
            if not fields:
                fail(f"{name}: a record without properties is not supported")
            body += ["  }", "  deriving (Show, Eq, Generic)", ""]
            table_name = f"{prefix}JsonNames"
            if any(fname == table_name for fname, _ in table):
                fail(f"{name}: a property gives the name {table_name}")
            body.append(f"{table_name} :: [(String, String)]")
            body.append(f"{table_name} =")
            for i, (fname, pname) in enumerate(table):
                body.append(f"  {'[' if i == 0 else ','} ({hs_string(fname)}, {hs_string(pname)})")
            body += ["  ]", ""]
            body += [f"instance FromJSON {name} where",
                     f"  parseJSON = genericParseJSON (recordOptions {prefix}JsonNames)", "",
                     f"instance ToJSON {name} where",
                     f"  toJSON = genericToJSON (recordOptions {prefix}JsonNames)",
                     f"  toEncoding = genericToEncoding (recordOptions {prefix}JsonNames)", ""]
    head = [
        f"-- Generated by scripts/generate.py from schema/exponential-core.openapi.json (schema {hash_}).",
        "-- Never edit this file: change the generator and run scripts/generate.sh.",
        "{-# LANGUAGE DeriveGeneric #-}",
        "{-# LANGUAGE OverloadedStrings #-}",
        "",
        "-- | The value types of the Exponential content REST API: a record for every object schema of the kernel's",
        "-- core contract (aeson instances through Generic deriving, with the JSON names of the contract), and a sum",
        "-- type for every enum, which keeps a value it does not know as @...Unknown@.",
        "module ExponentialCMS.Models",
        "  ( " + "\n  , ".join(exports),
        "  ) where",
        "",
        "import Data.Aeson",
        "  ( FromJSON (..)",
        "  , Object",
        "  , Options (..)",
        "  , ToJSON (..)",
        "  , Value (String)",
        "  , defaultOptions",
        "  , genericParseJSON",
        "  , genericToEncoding",
        "  , genericToJSON",
        "  , withText",
        "  )",
        "import Data.Maybe (fromMaybe)",
        "import Data.Text (Text)",
        "import Data.Time (UTCTime)",
        "import GHC.Generics (Generic)",
        "",
        "recordOptions :: [(String, String)] -> Options",
        "recordOptions table =",
        "  defaultOptions",
        "    { fieldLabelModifier = \\name -> fromMaybe name (lookup name table)",
        "    , omitNothingFields = False",
        "    }",
        "",
    ]
    uses_object = any("Object" in line for line in body)
    if not uses_object:
        head = [line for line in head if line != "  , Object"]
    if not any("UTCTime" in line for line in body):
        head = [line for line in head if "UTCTime" not in line]
    return "\n".join(head + body).rstrip() + "\n"


def encoder(ir):
    kind = ir[0]
    if kind == "penum":
        return f"{camel(ir[1])}ToText"
    return {"Text": "id", "Int": "showInt", "Bool": "showBool"}[ir[1]]


def model_names(contract):
    """Every name ExponentialCMS.Models brings into scope, so an argument never shadows one."""
    names = set()
    for name, entry in contract.types.items():
        prefix = camel(name)
        if entry[0] == "record":
            names.update(prefix + pascal(pname) for pname, _, _ in entry[1])
            names.add(f"{prefix}JsonNames")
        elif entry[0] == "enum":
            names.update({f"{prefix}ToText", f"{prefix}FromText"})
    return names


def api(contract, hash_):
    taken = model_names(contract) | {camel(op["id"]) for op in contract.operations} | {"schemaHash", "operations"}

    def var(name):
        v = camel(name)
        while v in KEYWORDS or v in taken:
            v += "'"
        return v

    exports = ["schemaHash", "operations"]
    body = []
    for ename, (values, description) in contract.param_enums.items():
        exports.append(f"{ename} (..)")
        exports.append(f"{camel(ename)}ToText")
        cons = [(ename + pascal(v), v) for v in values]
        body += doc(description or f"The values of the parameter {ename}.")
        body.append(f"data {ename}")
        for i, (c, v) in enumerate(cons):
            body.append(f"  {'=' if i == 0 else '|'} {c}")
            body += doc(hs_string(v), "    ", "^")
        body += ["  deriving (Show, Eq, Ord, Enum, Bounded)", ""]
        body += doc(f"The value of '{ename}' as the API reads it.", raw=True)
        body.append(f"{camel(ename)}ToText :: {ename} -> Text")
        body += [f"{camel(ename)}ToText {c} = {hs_string(v)}" for c, v in cons]
        body.append("")
    summary_lines = []
    for op in contract.operations:
        fname = camel(op["id"])
        pname = pascal(op["id"]) + "Params"
        required = [p for p in op["params"] if p["required"]]
        optional = [p for p in op["params"] if not p["required"]]
        result = hs_type(op["result"])
        result_paren = f"({result})" if " " in result else result
        args = [var(p["name"]) for p in required]
        if len(set(args)) != len(args):
            fail(f"{op['id']}: two parameters have one name")
        types = [hs_type(p["ir"]) for p in required]
        if optional:
            exports += [f"{pname} (..)", f"default{pname}"]
            body += doc(f"The optional parameters of '{fname}'; start from 'default{pname}'.", raw=True)
            body.append(f"data {pname} = {pname}")
            for i, p in enumerate(optional):
                body.append(f"  {'{' if i == 0 else ','} {camel(op['id'])}{pascal(p['name'])} :: "
                            f"{strict(('maybe', p['ir']))}")
                body += doc(p["description"] or f"The {p['in']} parameter {p['name']}.", "    ", "^")
            body += ["  }", "  deriving (Show, Eq)", ""]
            body += doc(f"No optional parameter of '{fname}' set.", raw=True)
            body.append(f"default{pname} :: {pname}")
            body.append(f"default{pname} = {pname} " + " ".join("Nothing" for _ in optional))
            body.append("")
            args.append("params")
            types.append(pname)
        exports += [fname, f"{fname}WithMeta"]
        title = f"{op['method']} {op['path']}"
        summary_lines.append(f"-- * '{fname}': {op['method']} {escape_path(op['path'])}")
        body += doc(f"{title}: {op['summary'] or op['id']}") + ["--"] + doc(
            f"The answer only; '{fname}WithMeta' gives its headers too.", marker="", raw=True)
        sig = " -> ".join(["Client"] + types)
        body.append(f"{fname} :: {sig} -> IO (Either Error {result_paren})")
        body.append(f"{fname} {' '.join(['client'] + args)} =")
        body.append(f"  fmap (fmap responseValue) ({fname}WithMeta {' '.join(['client'] + args)})")
        body.append("")
        body += doc(f"{op['method']} {escape_path(op['path'])}, with the headers of the answer "
                    "('ExponentialCMS.Types.Meta').", raw=True)
        body.append(f"{fname}WithMeta :: {sig} -> IO (Either Error (Response {result_paren}))")
        body.append(f"{fname}WithMeta {' '.join(['client'] + args)} =")
        body.append("  perform")
        body.append("    client")
        body.append("    Operation")
        body.append(f"      {{ operationId = {hs_string(op['id'])}")
        body.append(f"      , operationMethod = {hs_string(op['method'])}")
        segs = []
        for kind, value in op["segments"]:
            if kind == "text":
                segs.append(hs_string(value))
            else:
                p = next(p for p in op["params"] if p["name"] == value)
                enc = encoder(p["ir"])
                segs.append(var(value) if enc == "id" else f"{enc} {var(value)}")
        body.append(f"      , operationPath = [{', '.join(segs)}]")

        def entry(p):
            if p["required"]:
                enc = encoder(p["ir"])
                value = var(p["name"]) if enc == "id" else f"({enc} {var(p['name'])})"
                return f"({hs_string(p['name'])}, Just {value})"
            getter = f"{camel(op['id'])}{pascal(p['name'])} params"
            enc = encoder(p["ir"])
            value = getter if enc == "id" else f"fmap {enc} ({getter})"
            return f"({hs_string(p['name'])}, {value})"

        for key, location in (("operationQuery", "query"), ("operationHeaders", "header")):
            entries = [entry(p) for p in op["params"] if p["in"] == location]
            if not entries:
                body.append(f"      , {key} = []")
            else:
                body.append(f"      , {key} =")
                for i, e in enumerate(entries):
                    body.append(f"          {'[' if i == 0 else ','} {e}")
                body.append("          ]")
        body.append(f"      , operationAcceptsLanguage = {op['language']}")
        body.append(f"      , operationAcceptsImageAliases = {op['image_aliases']}")
        body.append("      }")
        body.append("")
    head = [
        f"-- Generated by scripts/generate.py from schema/exponential-core.openapi.json (schema {hash_}).",
        "-- Never edit this file: change the generator and run scripts/generate.sh.",
        "{-# LANGUAGE OverloadedStrings #-}",
        "",
        "-- | Every operation of the Exponential content REST API (@\\/api\\/content\\/v1@), one function each, and a",
        "-- @...WithMeta@ variant that gives the headers of the answer too:",
        "--",
        *summary_lines,
        "--",
        "-- The required parameters are arguments; the optional ones are a record that starts from its",
        "-- @default...Params@. The language and image aliases of the 'Client' are sent when an operation takes",
        "-- them and the parameters do not set their own.",
        "module ExponentialCMS.API",
        "  ( " + "\n  , ".join(exports),
        "  ) where",
        "",
        "import Data.Aeson (Object)",
        "import Data.Text (Text)",
        "import Data.Time (UTCTime)",
        "import ExponentialCMS.Internal.Request (Operation (..), perform, showBool, showInt)",
        "import ExponentialCMS.Models",
        "import ExponentialCMS.Types (Client, Error, Response (..))",
        "",
        "-- | The schema hash of the contract this client was generated from (@X-Exponential-Schema@).",
        "schemaHash :: Text",
        f"schemaHash = {hs_string(hash_)}",
        "",
        "-- | The operation ids of the contract, in its order.",
        "operations :: [Text]",
        "operations =",
    ]
    for i, op in enumerate(contract.operations):
        head.append(f"  {'[' if i == 0 else ','} {hs_string(op['id'])}")
    head += ["  ]", ""]
    text = "\n".join(head + body).rstrip() + "\n"
    signatures = "\n".join(line for line in body if " :: " in line)
    if not any(word in signatures for word in ("Object",)):
        text = text.replace("import Data.Aeson (Object)\n", "")
    if "UTCTime" not in signatures:
        text = text.replace("import Data.Time (UTCTime)\n", "")
    for helper in ("showBool", "showInt"):
        if text.count(helper) == 1:
            text = text.replace(f", {helper}", "").replace(f"{helper}, ", "")
    return text


def main():
    document = json.loads(SCHEMA.read_text())
    if not str(document.get("openapi", "")).startswith("3.1"):
        fail("the contract is not OpenAPI 3.1")
    hash_ = document["info"].get("x-exponential-schema-hash")
    if not hash_:
        fail("the contract has no info.x-exponential-schema-hash")
    contract = Contract(document)
    MODELS_HS.parent.mkdir(parents=True, exist_ok=True)
    MODELS_HS.write_text(models(contract, hash_))
    API_HS.write_text(api(contract, hash_))
    print(f"PASS generated {len(contract.types)} types and {len(contract.operations)} operations, schema {hash_}")


if __name__ == "__main__":
    main()
