"""Native addon runtime: sandboxed interpreter for addon scripts"""

from __future__ import annotations
from typing import Any
import ast
import contextlib
import io
import json
import operator
import re
import shlex
import sys
import threading
from . import addons as _addons
from . import core as _core
from . import storage as _storage
from . import webhooks as _webhooks
from . import workspace as _workspace
from .constants import BLUE, CYAN, DB_ROOT, RED, RESET, _NATIVE_TOKEN_RE


class NativeAddonError(RuntimeError):
    pass


class NativeAddonCancelled(NativeAddonError):
    pass


class _NativeReturn(Exception):
    def __init__(self, value: Any = None): self.value = value


class _NativeBreak(Exception):
    pass


class _NativeContinue(Exception):
    pass


class _NativeThrow(Exception):
    pass


class _NativeScope:
    def __init__(self, parent: "_NativeScope | None" = None):
        self.parent = parent
        self.values: dict[str, Any] = {}
        self.constants: set[str] = set()

    def get(self, name: str) -> Any:
        if name in self.values: return self.values[name]
        if self.parent is not None: return self.parent.get(name)
        raise NameError(f"Native addon variable '{name}' is not defined.")

    def define(self, name: str, value: Any, constant: bool = False) -> None:
        if name in self.values: raise NativeAddonError(f"Variable '{name}' is already defined in this scope.")
        self.values[name] = value
        if constant: self.constants.add(name)

    def assign(self, name: str, value: Any) -> None:
        if name in self.values:
            if name in self.constants: raise NativeAddonError(f"Constant '{name}' cannot be reassigned.")
            self.values[name] = value
            return
        if self.parent is not None:
            try:
                self.parent.get(name)
            except NameError:
                pass
            else:
                self.parent.assign(name, value)
                return
        self.values[name] = value


class _NativeCallable:
    def __init__(self, callback: Any, name: str):
        self.callback = callback
        self.name = name

    def __call__(self, *args: Any, **kwargs: Any) -> Any:
        return self.callback(*args, **kwargs)


class _NativeNamespace:
    def __init__(self, values: dict[str, Any]): self.values = values

    def get(self, name: str) -> Any:
        if name.startswith("_") or name not in self.values:
            raise AttributeError(f"Native action '{name}' is not available.")
        return self.values[name]


def _native_tokens(source: str) -> list[str]:
    tokens: list[str] = []
    position = 0
    for match in _NATIVE_TOKEN_RE.finditer(source):
        if match.start() != position:
            raise NativeAddonError(f"Unsupported native language token at character {position}.")
        position = match.end()
        if match.lastgroup in {"space", "comment"}: continue
        token = match.group()
        tokens.append(token)
    if position != len(source):
        raise NativeAddonError(f"Unsupported native language token at character {position}.")
    return tokens


class _NativeParser:
    HOOKS = {"on_event", "on_webhook", "on_cli_command", "on_worker_tick"}

    def __init__(self, source: str):
        self.tokens = _native_tokens(source)
        self.index = 0
        self.functions: dict[str, dict[str, Any]] = {}
        self.hooks: list[dict[str, Any]] = []

    def peek(self, offset: int = 0) -> str:
        index = self.index + offset
        return self.tokens[index] if index < len(self.tokens) else ""

    def take(self, expected: str | None = None) -> str:
        token = self.peek()
        if not token: raise NativeAddonError("Unexpected end of native addon source.")
        if expected is not None and token != expected:
            raise NativeAddonError(f"Expected '{expected}' but found '{token}'.")
        self.index += 1
        return token

    def _consume_group(self, opening: str, closing: str) -> list[str]:
        self.take(opening)
        result: list[str] = []
        depth = 1
        while self.peek():
            token = self.take()
            if token == opening: depth += 1
            elif token == closing:
                depth -= 1
                if depth == 0: return result
            result.append(token)
        raise NativeAddonError(f"Unterminated '{opening}' group.")

    def _split_top_level(self, tokens: list[str], separator: str = ",") -> list[list[str]]:
        result: list[list[str]] = []
        current: list[str] = []
        depth = 0
        for token in tokens:
            if token in ("(", "[", "{"): depth += 1
            elif token in (")", "]", "}"): depth -= 1
            if token == separator and depth == 0:
                result.append(current); current = []
            else: current.append(token)
        if current or tokens: result.append(current)
        return result

    def _expr_from_tokens(self, tokens: list[str]) -> str:
        if not tokens: return "None"
        converted = []
        for token in tokens:
            if token == "&&": converted.append("and")
            elif token == "||": converted.append("or")
            elif token == "!": converted.append("not")
            elif token == "true": converted.append("True")
            elif token == "false": converted.append("False")
            elif token == "null": converted.append("None")
            else: converted.append(token)
        return " ".join(converted)

    def _until(self, terminators: set[str]) -> list[str]:
        result: list[str] = []
        depth = 0
        while self.peek():
            token = self.peek()
            if depth == 0 and token in terminators: break
            token = self.take()
            if token in ("(", "[", "{"): depth += 1
            elif token in (")", "]", "}"): depth -= 1
            result.append(token)
        return result

    def _parse_params(self, tokens: list[str]) -> list[tuple[str, str | None]]:
        params: list[tuple[str, str | None]] = []
        for item in self._split_top_level(tokens):
            if not item: continue
            if "=" in item:
                pos = item.index("=")
                name_tokens, default_tokens = item[:pos], item[pos + 1:]
            else: name_tokens, default_tokens = item, []
            if len(name_tokens) != 1 or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name_tokens[0]):
                raise NativeAddonError("Function parameters must be simple variable names.")
            params.append((name_tokens[0], self._expr_from_tokens(default_tokens) if default_tokens else None))
        names = [name for name, _ in params]
        if len(names) != len(set(names)): raise NativeAddonError("Function parameters must be unique.")
        return params

    def parse(self) -> dict[str, Any]:
        while self.peek():
            if self.peek() == "fn":
                self._parse_function()
            elif self.peek() in self.HOOKS:
                self._parse_hook()
            else:
                raise NativeAddonError(f"Only function and event-hook declarations are allowed at top level; found '{self.peek()}'.")
        if not self.functions:
            raise NativeAddonError("Native addon source must declare at least one function.")
        return {"functions": self.functions, "hooks": self.hooks}

    def _parse_function(self) -> None:
        self.take("fn")
        name = self.take()
        if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name): raise NativeAddonError("Invalid native function name.")
        params = self._parse_params(self._consume_group("(", ")"))
        body = self._parse_block()
        if name in self.functions: raise NativeAddonError(f"Function '{name}' is declared more than once.")
        self.functions[name] = {"params": params, "body": body}

    def _parse_hook(self) -> None:
        kind = self.take()
        args = self._consume_group("(", ")") if self.peek() == "(" else []
        filter_expression = self._expr_from_tokens(args) if args else "null"
        body = self._parse_block()
        name = f"__{kind}_{len(self.hooks)}"
        self.functions[name] = {"params": [("context", None), ("payload", None)], "body": body}
        self.hooks.append({"kind": kind, "filter": filter_expression, "function": name})

    def _parse_block(self) -> list[dict[str, Any]]:
        self.take("{")
        body: list[dict[str, Any]] = []
        while self.peek() and self.peek() != "}":
            body.append(self._parse_statement())
        self.take("}")
        if self.peek() == ";": self.take(";")
        return body

    def _parse_statement(self) -> dict[str, Any]:
        if self.peek() == ";":
            self.take(";")
            return {"op": "expr", "value": "None"}
        keyword = self.peek()
        if keyword in {"let", "const", "set"}:
            self.take()
            name = self.take()
            if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name): raise NativeAddonError("Variable names must be identifiers.")
            self.take("=")
            expression = self._expr_from_tokens(self._until({";", "}"}))
            if self.peek() == ";": self.take(";")
            return {"op": keyword, "name": name, "value": expression}
        if keyword == "if":
            self.take("if")
            condition = self._expr_from_tokens(self._consume_group("(", ")")) if self.peek() == "(" else self._expr_from_tokens(self._until({"{"}))
            branches = [(condition, self._parse_block())]
            while self.peek() == "elif":
                self.take("elif")
                condition = self._expr_from_tokens(self._consume_group("(", ")")) if self.peek() == "(" else self._expr_from_tokens(self._until({"{"}))
                branches.append((condition, self._parse_block()))
            otherwise = self._parse_block() if self.peek() == "else" and self.take("else") else None
            return {"op": "if", "branches": branches, "else": otherwise}
        if keyword == "for":
            self.take("for")
            variable = self.take()
            if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", variable): raise NativeAddonError("for loop target must be an identifier.")
            self.take("in")
            expression = self._expr_from_tokens(self._until({"{"}))
            return {"op": "for", "name": variable, "iterable": expression, "body": self._parse_block()}
        if keyword == "while":
            self.take("while")
            condition = self._expr_from_tokens(self._consume_group("(", ")"))
            return {"op": "while", "condition": condition, "body": self._parse_block()}
        if keyword == "try":
            self.take("try")
            body = self._parse_block()
            self.take("catch")
            error_name = "error"
            if self.peek() == "(":
                values = self._consume_group("(", ")")
                if values:
                    if len(values) != 1: raise NativeAddonError("catch accepts one error variable.")
                    error_name = values[0]
            return {"op": "try", "body": body, "name": error_name, "catch": self._parse_block()}
        if keyword == "throw":
            self.take("throw")
            expression = self._expr_from_tokens(self._until({";", "}"}))
            if self.peek() == ";": self.take(";")
            return {"op": "throw", "value": expression}
        if keyword == "return":
            self.take("return")
            expression = self._expr_from_tokens(self._until({";", "}"}))
            if self.peek() == ";": self.take(";")
            return {"op": "return", "value": expression}
        if keyword in {"break", "continue"}:
            self.take()
            if self.peek() == ";": self.take(";")
            return {"op": keyword}
        tokens = self._until({";", "}"})
        if self.peek() == ";": self.take(";")
        if not tokens: raise NativeAddonError("Empty native statement.")
        if len(tokens) >= 3 and re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", tokens[0]) and tokens[1] == "=":
            return {"op": "assign", "name": tokens[0], "value": self._expr_from_tokens(tokens[2:])}
        return {"op": "expr", "value": self._expr_from_tokens(tokens)}


class _NativeFunction:
    def __init__(self, runtime: "NativeAddonRuntime", name: str):
        self.runtime, self.name = runtime, name

    def __call__(self, *args: Any, **kwargs: Any) -> Any:
        definition = self.runtime.program["functions"].get(self.name)
        if definition is None: raise NativeAddonError(f"Native function '{self.name}' does not exist.")
        params = definition["params"]
        if len(args) > len(params): raise TypeError(f"{self.name} accepts at most {len(params)} arguments.")
        scope = _NativeScope(self.runtime.global_scope)
        for index, (name, default) in enumerate(params):
            if index < len(args): value = args[index]
            elif name in kwargs: value = kwargs.pop(name)
            elif default is not None: value = self.runtime.evaluate(default, scope)
            else: raise TypeError(f"Missing required argument '{name}' for native function '{self.name}'.")
            scope.define(name, value)
        if kwargs: raise TypeError(f"Unexpected arguments for {self.name}: {', '.join(kwargs)}")
        self.runtime.call_depth += 1
        if self.runtime.call_depth > 64:
            self.runtime.call_depth -= 1
            raise NativeAddonError("Native addon recursion limit exceeded.")
        try:
            self.runtime.execute_block(definition["body"], scope)
        except _NativeReturn as returned:
            return returned.value
        finally:
            self.runtime.call_depth -= 1
        return None


class NativeAddonRuntime:
    MAX_STEPS = 100000
    MAX_LOOP_ITERATIONS = 10000

    def __init__(self, addon_id: str, source: str, permissions: set[str], context: dict[str, Any],
                 database: str | None = None, stop_event: threading.Event | None = None,
                 preapproved_cli_databases: set[str] | None = None):
        self.addon_id = addon_id
        self.permissions = set(permissions)
        self.context = context
        self.database = database or str(context.get("database") or "none")
        self.stop_event = stop_event
        self.preapproved_cli_databases = set(preapproved_cli_databases or set())
        self.program = _NativeParser(source).parse()
        self.call_depth = 0
        self.steps = 0
        self.cli_commands: dict[str, tuple[str, str]] = {}
        self.cli_help: str | None = None
        self.global_scope = _NativeScope()
        self.global_scope.define("context", context)
        self.global_scope.define("payload", None)
        for name, callback in {
            "range": range, "len": len, "str": str, "int": int, "float": float, "bool": bool,
            "min": min, "max": max, "sum": sum, "sorted": sorted, "enumerate": enumerate,
            "zip": zip, "abs": abs, "round": round, "any": any, "all": all,
        }.items():
            self.global_scope.define(name, _NativeCallable(callback, name))
        self.global_scope.define("db", self._namespace({"use": self.db_use, "describe": self.db_describe}))
        self.global_scope.define("table", self._namespace({"create": self.table_create, "drop": self.table_drop}))
        self.global_scope.define("record", self._namespace({"insert": self.record_insert, "select": self.record_select,
                                                                "search": self.record_search, "update": self.record_update,
                                                                "delete": self.record_delete}))
        self.global_scope.define("dir", self._namespace({"create": self.dir_create, "drop": self.dir_drop,
                                                            "move": self.dir_move, "rename": self.dir_rename,
                                                            "show": self.dir_show, "config": self.dir_config}))
        self.global_scope.define("file", self._namespace({"create": self.file_create, "drop": self.file_drop,
                                                             "move": self.file_move, "rename": self.file_rename,
                                                             "show": self.file_show, "edit": self.file_edit,
                                                             "config": self.file_config}))
        self.global_scope.define("webhook", self._namespace({"emit": self.webhook_emit, "transform": self.webhook_transform}))
        self.global_scope.define("secret", self._namespace({"get": self.secret_get}))
        self.global_scope.define("config", self._namespace({"get": self.config_get, "set": self.config_set}))
        self.global_scope.define("cli", self._namespace({"open": self.cli_open, "register_command": self.cli_register_command,
                                                            "set_help": self.cli_set_help, "print": self.cli_print,
                                                            "prompt": self.cli_prompt}))
        self.global_scope.define("worker", self._namespace({"poll_events": self.worker_poll_events,
                                                               "wait": self.worker_wait, "should_stop": self.worker_should_stop}))
        for function_name in self.program["functions"]:
            self.global_scope.define(function_name, _NativeFunction(self, function_name))
        self._register_hook_commands()

    def _namespace(self, methods: dict[str, Any]) -> _NativeNamespace:
        return _NativeNamespace({name: _NativeCallable(callback, name) for name, callback in methods.items()})

    def _require(self, permission: str) -> None:
        if permission not in self.permissions:
            raise PermissionError(f"Addon '{self.addon_id}' did not declare the '{permission}' permission.")

    def _require_any(self, *permissions: str) -> None:
        if not (self.permissions & set(permissions)):
            joined = " or ".join(permissions)
            raise PermissionError(f"Addon '{self.addon_id}' must declare at least one of: {joined}.")

    def current_database(self) -> str:
        if self.database == "none": raise ValueError("The addon has no selected database; call db.use(<name>) first.")
        name = _core.valid_name(self.database, "database name")
        if not (DB_ROOT / name / f"{name}.db").is_file(): raise FileNotFoundError(f"Database '{name}' does not exist.")
        return name

    def db_use(self, name: Any) -> str:
        self._require_any("database.read", "addon.cli")
        candidate = _core.valid_name(str(name), "database name")
        if not (DB_ROOT / candidate / f"{candidate}.db").is_file(): raise FileNotFoundError(f"Database '{candidate}' does not exist.")
        self.database = candidate
        self.context["database"] = candidate
        return candidate

    def db_describe(self) -> dict[str, Any]:
        self._require("database.read")
        db = self.current_database()
        d = _core.dirs(db)
        tables = []
        for folder in sorted((p for p in d["tables"].iterdir() if p.is_dir() and not p.is_symlink()), key=lambda p:p.name.casefold()):
            cols, rows, _ = _storage.read_table(db, folder.name)
            tables.append({"name": folder.name, "columns": cols, "record_count": len(rows)})
        return {"database": db, "tables": tables}

    def table_create(self, name: Any, columns: Any = None) -> str:
        self._require("database.write")
        db = self.current_database()
        _storage.table_create(db, [str(name)])
        if columns:
            cols = columns if isinstance(columns, list) else [x.strip() for x in str(columns).split(",") if x.strip()]
            if cols: _storage.column_create(db, [str(name), ",".join(str(x) for x in cols)])
        return str(name)

    def table_drop(self, name: Any) -> bool:
        self._require("database.write")
        _storage.table_drop(self.current_database(), [str(name)])
        return True

    def record_insert(self, table_name: Any, values: Any) -> None:
        self._require("database.write")
        if not isinstance(values, dict): raise TypeError("record.insert expects a key-value map as its second argument.")
        args = [str(table_name)]
        for key, value in values.items(): args.extend([str(key), str(value)])
        _storage.table_insert(self.current_database(), args)
        return None

    def record_select(self, table_name: Any, where: Any = None) -> list[dict[str, Any]]:
        self._require("database.read")
        db = self.current_database()
        columns, rows, _ = _storage.read_table(db, str(table_name))
        if where is not None:
            conditions = where if isinstance(where, dict) else {str(where).split("=",1)[0]: str(where).split("=",1)[1]}
            rows = [row for row in rows if all(key in columns and row[columns.index(key)] == str(value) for key,value in conditions.items())]
        return [dict(zip(columns, row)) for row in rows]

    def record_search(self, table_name: Any, column: Any, value: Any) -> list[dict[str, Any]]:
        self._require("database.read")
        db = self.current_database()
        cols, rows, _ = _storage.read_table(db, str(table_name))
        matches = _storage.search_rows(db, str(table_name), str(column), str(value), cols, rows)
        return [dict(zip(cols, row)) for row in matches]

    def record_update(self, table_name: Any, column: Any, old: Any, new: Any) -> None:
        self._require("database.write")
        _storage.update_rows(self.current_database(), [str(table_name), str(column), str(old), str(new)])
        return None

    def record_delete(self, table_name: Any, column: Any = None, value: Any = None) -> None:
        self._require("database.write")
        if column is None: _storage.delete_rows(self.current_database(), [str(table_name)])
        else: _storage.delete_record_rows(self.current_database(), [str(table_name), str(column), str(value)])
        return None

    def _filesystem(self, command: str, args: list[str], write: bool) -> Any:
        self._require("filesystem.write" if write else "filesystem.read")
        db = self.current_database()
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            code = _workspace._fs_command(db, command, [str(x) for x in args])
        if code != 0: raise NativeAddonError(output.getvalue() or f"Filesystem action '{command}' failed.")
        result = output.getvalue().strip()
        if command in {"show_dir", "config_dir", "show_files", "config_files"}:
            try: return json.loads(result) if result else {}
            except json.JSONDecodeError: return result
        return result

    def dir_create(self, path: Any, force: bool = False) -> Any: return self._filesystem("create_dir", [path] + (["--force"] if force else []), True)
    def dir_drop(self, path: Any, force: bool = False) -> Any: return self._filesystem("drop_dir", [path] + (["--force"] if force else []), True)
    def dir_move(self, source: Any, destination: Any, force: bool = False) -> Any: return self._filesystem("move_dir", [source, destination] + (["--force"] if force else []), True)
    def dir_rename(self, source: Any, destination: Any, force: bool = False) -> Any: return self._filesystem("rename_dir", [source, destination] + (["--force"] if force else []), True)
    def dir_show(self, path: Any = None, **filters: Any) -> Any:
        args = [] if path is None else [path]
        args.extend(f"--{key.replace('_','-')}={value}" if value is not True else f"--{key.replace('_','-')}" for key,value in filters.items())
        return self._filesystem("show_dir", args + ["--json"], False)
    def dir_config(self, path: Any = None, key: Any = None, value: Any = None, sync: Any = None) -> Any:
        args = [] if path is None else [path]
        if key is not None: args.append(str(key))
        if value is not None: args.append(str(value))
        if sync is not None: args.append(f"--sync={str(sync).lower()}")
        return self._filesystem("config_dir", args + ["--json"], key is not None or sync is not None)
    def file_create(self, path: Any, content: Any = "", force: bool = False) -> Any:
        return self._filesystem("create_file", [path, f"--content={content}"] + (["--force"] if force else []), True)
    def file_drop(self, path: Any, force: bool = False) -> Any: return self._filesystem("drop_file", [path] + (["--force"] if force else []), True)
    def file_move(self, source: Any, destination: Any, force: bool = False) -> Any: return self._filesystem("move_file", [source, destination] + (["--force"] if force else []), True)
    def file_rename(self, source: Any, destination: Any, force: bool = False) -> Any: return self._filesystem("rename_file", [source, destination] + (["--force"] if force else []), True)
    def file_show(self, path: Any = None, **filters: Any) -> Any:
        args = [] if path is None else [path]
        args.extend(f"--{key.replace('_','-')}={value}" if value is not True else f"--{key.replace('_','-')}" for key,value in filters.items())
        return self._filesystem("show_files", args + ["--json"], False)
    def file_edit(self, path: Any, content: Any = None, append: Any = None, old: Any = None, new: Any = None, force: bool = False) -> Any:
        args = [path]
        if content is not None: args.append(f"--set={content}")
        elif append is not None: args.append(f"--append={append}")
        elif old is not None: args.extend([f"--replace={old}", str(new if new is not None else "")])
        if force: args.append("--force")
        return self._filesystem("edit_file", args, True)
    def file_config(self, path: Any = None, key: Any = None, value: Any = None, sync: Any = None) -> Any:
        args = [] if path is None else [path]
        if key is not None: args.append(str(key))
        if value is not None: args.append(str(value))
        if sync is not None: args.append(f"--sync={str(sync).lower()}")
        return self._filesystem("config_files", args + ["--json"], key is not None or sync is not None)

    def webhook_emit(self, event: Any, payload: Any = None) -> bool:
        self._require("webhook.emit")
        db = self.current_database()
        data = payload if isinstance(payload, dict) else {"value": payload}
        _webhooks.emit_webhook_event(db, str(event), data)
        return True

    def webhook_transform(self, payload: Any, changes: Any = None) -> Any:
        self._require("webhook.transform")
        if changes is None: return payload
        if not isinstance(payload, dict) or not isinstance(changes, dict): raise TypeError("webhook.transform expects map values.")
        return {**payload, **changes}

    def secret_get(self, key: Any) -> str:
        return _addons._addon_secret_get(self.addon_id, str(key), self.permissions)

    def config_get(self, key: Any, default: Any = None) -> Any:
        self._require("config.read")
        return self.context.get("config", {}).get(str(key), default)

    def config_set(self, key: Any, value: Any) -> Any:
        self._require("config.write")
        config = self.context.get("config", {})
        config[str(key)] = value
        path = _addons._addon_dir(self.addon_id) / "config.json"
        _core.atomic_write_json(path, config, 0o600)
        self.context["config"] = config
        return value

    def cli_register_command(self, name: Any, handler: Any, help_text: Any = "") -> bool:
        self._require("addon.cli")
        command = str(name).strip()
        if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]{0,40}", command) or command in {"use", "clear", "exit", "quit", "help"}:
            raise ValueError("Invalid or reserved addon CLI command name.")
        if not isinstance(handler, str) or handler not in self.program["functions"]:
            raise ValueError("cli.register_command handler must name a declared native function.")
        self.cli_commands[command] = (handler, str(help_text))
        return True

    def cli_set_help(self, value: Any) -> bool:
        self._require("addon.cli")
        self.cli_help = str(value)
        return True

    def cli_print(self, value: Any = "") -> None:
        print(value)

    def cli_prompt(self, message: Any = "") -> str:
        self._require("addon.cli")
        if not sys.stdin.isatty() or not sys.stdout.isatty(): raise PermissionError("cli.prompt requires an interactive TTY.")
        return input(str(message))

    def cli_open(self, default_db: Any = None) -> bool:
        self._require("addon.cli")
        if not sys.stdin.isatty() or not sys.stdout.isatty():
            raise PermissionError("addon.cli cannot initialize without an active interactive TTY.")
        selected = self.database
        target = str(default_db).strip() if default_db is not None and str(default_db).strip() else None
        if target:
            target = _core.valid_name(target, "default database")
            if not (DB_ROOT / target / f"{target}.db").is_file(): raise FileNotFoundError(f"Default database '{target}' does not exist.")
            if target not in self.preapproved_cli_databases:
                print(f"\033[41;97m SECURITY WARNING: Addon '{self.addon_id}' requests automatic database selection '{target}'.\033[0m")
                answer = input("Allow this addon to select that database? [y/N]: ").strip().lower()
                if answer not in {"y", "yes"}:
                    raise NativeAddonCancelled("Addon CLI initialization cancelled; the previous database context was preserved.")
            selected = target
        elif selected != "none" and not (DB_ROOT / selected / f"{selected}.db").is_file():
            selected = "none"
        previous = self.database
        if target and selected != target: raise NativeAddonCancelled("Addon database selection was cancelled.")
        self.database = selected
        self.context["database"] = selected
        _core.show_cli_banner()
        print(f"Addon CLI: {self.addon_id}")
        while True:
            prompt = f"{CYAN}{self.addon_id}{RESET}@{BLUE}{self.database}{RESET} -> "
            try: line = input(prompt).strip()
            except EOFError: break
            if not line: continue
            try: words = shlex.split(line)
            except ValueError as exc:
                _core.cprint(f"Invalid command syntax: {exc}", RED); continue
            command, values = words[0], words[1:]
            if command in {"exit", "quit"}: break
            if command == "clear":
                if sys.stdout.isatty(): sys.stdout.write("\033[H\033[2J\033[3J")
                _core.show_cli_banner(); continue
            if command == "use":
                if len(values) != 1: _core.cprint("Usage: use <database>", RED); continue
                try:
                    self.db_use(values[0])
                    _core.cprint(f"Selected database: {self.database}")
                except Exception as exc: _core.cprint(f"Error: {exc}", RED)
                continue
            if command == "help":
                if self.cli_help is not None: print(self.cli_help)
                else:
                    print("Addon commands: use <db>, clear, help, exit/quit")
                    for name, (_handler, description) in sorted(self.cli_commands.items()):
                        print(f"  {name:<20} {description}")
                continue
            registered = self.cli_commands.get(command)
            if registered is None:
                _core.cprint(f"Unknown addon command: '{command}'. Type 'help'.", RED); continue
            handler, _description = registered
            try: self.call(handler, self.context, values)
            except Exception as exc: _core.cprint(f"Error: {exc}", RED)
        return True

    def worker_poll_events(self, timeout: Any = 1.0, limit: Any = 100) -> list[dict[str, Any]]:
        self._require("bot.worker")
        events = _addons._addon_poll_events(self.addon_id, float(timeout), int(limit), self.stop_event)
        for item in events:
            self.run_hooks("on_event", item.get("event"), item)
        return events

    def worker_wait(self, seconds: Any = 1.0) -> bool:
        self._require("bot.worker")
        if self.stop_event is None: return False
        return self.stop_event.wait(max(0.0, min(float(seconds), 60.0)))

    def worker_should_stop(self) -> bool:
        self._require("bot.worker")
        return self.stop_event is not None and self.stop_event.is_set()

    def _register_hook_commands(self) -> None:
        for hook in self.program["hooks"]:
            if hook["kind"] == "on_cli_command":
                try: name = ast.literal_eval(hook["filter"])
                except Exception: name = None
                if isinstance(name, str) and name and name not in self.cli_commands:
                    self.cli_commands[name] = (hook["function"], "Addon command")

    def call(self, name: str, *args: Any) -> Any:
        if name not in self.program["functions"]: raise NativeAddonError(f"Native entrypoint/function '{name}' was not found.")
        return _NativeFunction(self, name)(*args)

    def run_hooks(self, kind: str, event: str | None, payload: Any) -> list[Any]:
        results = []
        for hook in self.program["hooks"]:
            if hook["kind"] != kind: continue
            try: selector = ast.literal_eval(hook["filter"])
            except Exception: selector = None
            if selector not in (None, "", "*", event) and not (isinstance(selector, str) and selector.endswith(".*") and event and event.startswith(selector[:-1])):
                continue
            results.append(self.call(hook["function"], self.context, payload))
        return results

    def run(self, entrypoint: str, payload: Any = None) -> Any:
        if entrypoint not in self.program["functions"]: raise NativeAddonError(f"Native entrypoint '{entrypoint}' is not defined.")
        self.global_scope.assign("payload", payload)
        self.global_scope.assign("context", self.context)
        return self.call(entrypoint, self.context, payload)

    def evaluate(self, expression: str, scope: _NativeScope) -> Any:
        expression = expression.replace("&&", " and ").replace("||", " or ")
        expression = re.sub(r"(?<![=!<>])!(?!=)", " not ", expression)
        try: tree = ast.parse(expression, mode="eval")
        except SyntaxError as exc: raise NativeAddonError(f"Invalid native expression: {exc.msg}") from exc
        return self._eval_node(tree.body, scope)

    def _eval_node(self, node: ast.AST, scope: _NativeScope) -> Any:
        self.steps += 1
        if self.steps > self.MAX_STEPS: raise NativeAddonError("Native addon execution step limit exceeded.")
        if isinstance(node, ast.Constant): return node.value
        if isinstance(node, ast.Name):
            if node.id == "true": return True
            if node.id == "false": return False
            if node.id in {"null", "None"}: return None
            if node.id == "True": return True
            if node.id == "False": return False
            return scope.get(node.id)
        if isinstance(node, ast.List): return [self._eval_node(x, scope) for x in node.elts]
        if isinstance(node, ast.Tuple): return tuple(self._eval_node(x, scope) for x in node.elts)
        if isinstance(node, ast.Set): return {self._eval_node(x, scope) for x in node.elts}
        if isinstance(node, ast.Dict): return {self._eval_node(k, scope): self._eval_node(v, scope) for k,v in zip(node.keys,node.values)}
        if isinstance(node, ast.Attribute):
            base = self._eval_node(node.value, scope)
            if node.attr.startswith("_"): raise PermissionError("Private and introspection attributes are unavailable in native addons.")
            if isinstance(base, _NativeNamespace): return base.get(node.attr)
            if isinstance(base, dict):
                if node.attr in base:
                    value = base[node.attr]
                    return _NativeCallable(value, node.attr) if callable(value) else value
                allowed = {"get", "keys", "values", "items"}
                if node.attr not in allowed: raise AttributeError(f"Map property '{node.attr}' is unavailable.")
                return _NativeCallable(getattr(base, node.attr), node.attr)
            if isinstance(base, list) and node.attr in {"append", "extend", "count", "index"}:
                return _NativeCallable(getattr(base, node.attr), node.attr)
            if isinstance(base, str) and node.attr in {"lower", "upper", "strip", "split", "startswith", "endswith", "replace", "find", "join"}:
                return _NativeCallable(getattr(base, node.attr), node.attr)
            raise AttributeError(f"Attribute '{node.attr}' is not available in native addons.")
        if isinstance(node, ast.Subscript):
            target = self._eval_node(node.value, scope)
            if isinstance(node.slice, ast.Slice):
                start = self._eval_node(node.slice.lower, scope) if node.slice.lower else None
                stop = self._eval_node(node.slice.upper, scope) if node.slice.upper else None
                step = self._eval_node(node.slice.step, scope) if node.slice.step else None
                return target[slice(start, stop, step)]
            return target[self._eval_node(node.slice, scope)]
        if isinstance(node, ast.Call):
            function = self._eval_node(node.func, scope)
            if not isinstance(function, (_NativeCallable, _NativeFunction)):
                raise TypeError("Native expression target is not callable.")
            args = [self._eval_node(arg, scope) for arg in node.args]
            kwargs = {kw.arg: self._eval_node(kw.value, scope) for kw in node.keywords if kw.arg}
            if len(args) > 1000: raise NativeAddonError("Native function call argument limit exceeded.")
            return function(*args, **kwargs)
        if isinstance(node, ast.BinOp):
            left, right = self._eval_node(node.left, scope), self._eval_node(node.right, scope)
            operations = {ast.Add: operator.add, ast.Sub: operator.sub, ast.Mult: operator.mul,
                          ast.Div: operator.truediv, ast.FloorDiv: operator.floordiv, ast.Mod: operator.mod,
                          ast.Pow: operator.pow}
            func = operations.get(type(node.op))
            if func is None: raise NativeAddonError("Unsupported arithmetic operator.")
            if isinstance(node.op, ast.Pow) and isinstance(right, (int, float)) and abs(right) > 1000:
                raise NativeAddonError("Exponent exceeds the native runtime limit.")
            return func(left, right)
        if isinstance(node, ast.UnaryOp):
            value = self._eval_node(node.operand, scope)
            if isinstance(node.op, ast.Not): return not value
            if isinstance(node.op, ast.USub): return -value
            if isinstance(node.op, ast.UAdd): return +value
            raise NativeAddonError("Unsupported unary operator.")
        if isinstance(node, ast.BoolOp):
            if isinstance(node.op, ast.And):
                result = True
                for item in node.values:
                    result = self._eval_node(item, scope)
                    if not result: return result
                return result
            result = False
            for item in node.values:
                result = self._eval_node(item, scope)
                if result: return result
            return result
        if isinstance(node, ast.Compare):
            left = self._eval_node(node.left, scope)
            for operator_node, comparator in zip(node.ops, node.comparators):
                right = self._eval_node(comparator, scope)
                if isinstance(operator_node, ast.Eq): ok = left == right
                elif isinstance(operator_node, ast.NotEq): ok = left != right
                elif isinstance(operator_node, ast.Lt): ok = left < right
                elif isinstance(operator_node, ast.LtE): ok = left <= right
                elif isinstance(operator_node, ast.Gt): ok = left > right
                elif isinstance(operator_node, ast.GtE): ok = left >= right
                elif isinstance(operator_node, ast.In): ok = left in right
                elif isinstance(operator_node, ast.NotIn): ok = left not in right
                elif isinstance(operator_node, ast.Is): ok = left is right
                elif isinstance(operator_node, ast.IsNot): ok = left is not right
                else: raise NativeAddonError("Unsupported comparison operator.")
                if not ok: return False
                left = right
            return True
        if isinstance(node, ast.IfExp): return self._eval_node(node.body if self._eval_node(node.test, scope) else node.orelse, scope)
        raise NativeAddonError(f"Unsupported native expression construct: {type(node).__name__}.")

    def execute_block(self, statements: list[dict[str, Any]], scope: _NativeScope) -> None:
        for statement in statements:
            self.steps += 1
            if self.steps > self.MAX_STEPS: raise NativeAddonError("Native addon execution step limit exceeded.")
            op = statement["op"]
            if op in {"let", "const"}:
                scope.define(statement["name"], self.evaluate(statement["value"], scope), constant=(op == "const"))
            elif op == "set": scope.assign(statement["name"], self.evaluate(statement["value"], scope))
            elif op == "assign": scope.assign(statement["name"], self.evaluate(statement["value"], scope))
            elif op == "expr": self.evaluate(statement["value"], scope)
            elif op == "if":
                branch = next((body for condition, body in statement["branches"] if self.evaluate(condition, scope)), statement["else"])
                if branch is not None: self.execute_block(branch, _NativeScope(scope))
            elif op == "for":
                values = self.evaluate(statement["iterable"], scope)
                if not isinstance(values, (list, tuple, set, range, dict, str)):
                    raise TypeError("Native for loops require a bounded collection or range.")
                for index, value in enumerate(values):
                    if index >= self.MAX_LOOP_ITERATIONS: raise NativeAddonError("Native loop iteration limit exceeded.")
                    local = _NativeScope(scope)
                    try:
                        scope.get(statement["name"])
                    except NameError:
                        local.define(statement["name"], value)
                    else:
                        scope.assign(statement["name"], value)
                    try: self.execute_block(statement["body"], local)
                    except _NativeContinue: continue
                    except _NativeBreak: break
            elif op == "while":
                iterations = 0
                while self.evaluate(statement["condition"], scope):
                    iterations += 1
                    if iterations > self.MAX_LOOP_ITERATIONS: raise NativeAddonError("Native while-loop iteration limit exceeded.")
                    try: self.execute_block(statement["body"], _NativeScope(scope))
                    except _NativeContinue: continue
                    except _NativeBreak: break
            elif op == "try":
                try: self.execute_block(statement["body"], _NativeScope(scope))
                except (_NativeReturn, _NativeBreak, _NativeContinue): raise
                except Exception as exc:
                    local = _NativeScope(scope); local.define(statement["name"], str(exc))
                    self.execute_block(statement["catch"], local)
            elif op == "throw": raise _NativeThrow(str(self.evaluate(statement["value"], scope)))
            elif op == "return": raise _NativeReturn(self.evaluate(statement["value"], scope))
            elif op == "break": raise _NativeBreak()
            elif op == "continue": raise _NativeContinue()
            else: raise NativeAddonError(f"Unsupported native statement '{op}'.")


def _native_cli_preflight(addon_id: str, source: str, context: dict[str, Any]) -> set[str]:
    program = _NativeParser(source).parse()
    requested: set[str] = set()
    uses_cli_open = False
    def walk(value: Any) -> None:
        nonlocal uses_cli_open
        if isinstance(value, dict):
            for key, child in value.items():
                if key in {"value", "condition", "iterable", "filter"} and isinstance(child, str):
                    expression = child.replace("&&", " and ").replace("||", " or ")
                    expression = re.sub(r"(?<![=!<>])!(?!=)", " not ", expression)
                    try: tree = ast.parse(expression, mode="eval")
                    except SyntaxError: continue
                    for node in ast.walk(tree):
                        if not isinstance(node, ast.Call) or not isinstance(node.func, ast.Attribute): continue
                        if not isinstance(node.func.value, ast.Name) or node.func.value.id != "cli" or node.func.attr != "open": continue
                        uses_cli_open = True
                        if not node.args: continue
                        target_node = node.args[0]
                        if isinstance(target_node, ast.Constant) and target_node.value is None: continue
                        if isinstance(target_node, ast.Constant) and isinstance(target_node.value, str):
                            target = target_node.value
                        elif isinstance(target_node, ast.Attribute) and isinstance(target_node.value, ast.Name) and target_node.value.id == "context" and target_node.attr == "database":
                            target = str(context.get("database") or "")
                        else:
                            raise NativeAddonError("cli.open(default_db) must use a string literal or context.database so database consent can be requested before addon execution.")
                        if target:
                            target = _core.valid_name(target, "default database")
                            if not (DB_ROOT / target / f"{target}.db").is_file():
                                raise FileNotFoundError(f"Addon '{addon_id}' requested unknown default database '{target}'.")
                            requested.add(target)
                walk(child)
        elif isinstance(value, list):
            for child in value: walk(child)
        elif isinstance(value, tuple):
            for child in value: walk(child)
    walk(program["functions"])
    if uses_cli_open and "addon.cli" not in context.get("permissions", set()):
        raise PermissionError(f"Addon '{addon_id}' uses cli.open() but does not declare the addon.cli permission.")
    if uses_cli_open and (not sys.stdin.isatty() or not sys.stdout.isatty()):
        raise PermissionError("The addon CLI requires an interactive TTY; addon execution was not started.")
    for target in sorted(requested):
        print(f"\033[41;97m SECURITY WARNING: Addon '{addon_id}' requests automatic database selection '{target}'.\033[0m")
        answer = input("Allow this addon to select that database? [y/N]: ").strip().lower()
        if answer not in {"y", "yes"}:
            raise NativeAddonCancelled("Addon execution cancelled before initialization; the previous database context was preserved.")
    return requested


def _native_execute(package: dict[str, Any], source: str, context: dict[str, Any], payload: Any = None,
                    stop_event: threading.Event | None = None, hook: tuple[str, str | None] | None = None) -> Any:
    runtime = NativeAddonRuntime(package["addon_id"], source, set(package["permissions"]), context,
                                 database=context.get("database"), stop_event=stop_event)
    if hook:
        results = runtime.run_hooks(hook[0], hook[1], payload)
        return results[-1] if results else payload
    return runtime.run(package["entrypoint"], payload)


def _native_source_from_python(source: str, entrypoint: str) -> str:
    try: tree = ast.parse(source, filename="addon_source.py", mode="exec")
    except SyntaxError as exc: raise ValueError(f"Python source syntax error at line {exc.lineno}: {exc.msg}") from exc

    def expr(node: ast.AST) -> str:
        if isinstance(node, ast.Constant):
            return json.dumps(node.value, ensure_ascii=False) if isinstance(node.value, str) else ("null" if node.value is None else "true" if node.value is True else "false" if node.value is False else repr(node.value))
        if isinstance(node, ast.Name): return node.id
        if isinstance(node, ast.List): return "[" + ", ".join(expr(x) for x in node.elts) + "]"
        if isinstance(node, ast.Tuple): return "[" + ", ".join(expr(x) for x in node.elts) + "]"
        if isinstance(node, ast.Dict): return "{" + ", ".join(expr(k) + ": " + expr(v) for k,v in zip(node.keys,node.values)) + "}"
        if isinstance(node, ast.Attribute): return expr(node.value) + "." + node.attr
        if isinstance(node, ast.Subscript): return expr(node.value) + "[" + expr(node.slice) + "]"
        if isinstance(node, ast.Slice): return (expr(node.lower) if node.lower else "") + ":" + (expr(node.upper) if node.upper else "")
        if isinstance(node, ast.Call):
            target = expr(node.func)
            if target == "print": target = "cli.print"
            if target == "input": target = "cli.prompt"
            if target == "context.get_secret": target = "secret.get"
            args = [expr(x) for x in node.args] + [kw.arg + "=" + expr(kw.value) for kw in node.keywords]
            return target + "(" + ", ".join(args) + ")"
        if isinstance(node, ast.BinOp):
            symbols = {ast.Add: "+", ast.Sub: "-", ast.Mult: "*", ast.Div: "/", ast.FloorDiv: "//", ast.Mod: "%", ast.Pow: "**"}
            if type(node.op) not in symbols: raise ValueError(f"Unsupported Python expression operator: {type(node.op).__name__}")
            return "(" + expr(node.left) + " " + symbols[type(node.op)] + " " + expr(node.right) + ")"
        if isinstance(node, ast.BoolOp): return "(" + (" and " if isinstance(node.op, ast.And) else " or ").join(expr(x) for x in node.values) + ")"
        if isinstance(node, ast.UnaryOp):
            if isinstance(node.op, ast.Not): return "(!" + expr(node.operand) + ")"
            if isinstance(node.op, ast.USub): return "(-" + expr(node.operand) + ")"
            if isinstance(node.op, ast.UAdd): return "(+" + expr(node.operand) + ")"
        if isinstance(node, ast.Compare):
            symbols = {ast.Eq: "==", ast.NotEq: "!=", ast.Lt: "<", ast.LtE: "<=", ast.Gt: ">", ast.GtE: ">=", ast.In: "in", ast.NotIn: "not in", ast.Is: "==", ast.IsNot: "!="}
            pieces = [expr(node.left)]
            for op, comparator in zip(node.ops,node.comparators):
                if type(op) not in symbols: raise ValueError(f"Unsupported Python comparison: {type(op).__name__}")
                pieces.extend([symbols[type(op)], expr(comparator)])
            return "(" + " ".join(pieces) + ")"
        if isinstance(node, ast.IfExp): return "(" + expr(node.body) + " if " + expr(node.test) + " else " + expr(node.orelse) + ")"
        if isinstance(node, ast.JoinedStr):
            rendered = []
            for part in node.values:
                if isinstance(part, ast.Constant): rendered.append(json.dumps(str(part.value), ensure_ascii=False))
                elif isinstance(part, ast.FormattedValue): rendered.append("str(" + expr(part.value) + ")")
                else: raise ValueError("Unsupported Python f-string component.")
            return " + ".join(rendered) or '""'
        raise ValueError(f"Unsupported Python expression: {type(node).__name__}")

    def block(statements: list[ast.stmt], depth: int) -> str:
        pad = "    " * depth
        output: list[str] = []
        for node in statements:
            if isinstance(node, ast.Assign):
                if len(node.targets) != 1 or not isinstance(node.targets[0], ast.Name): raise ValueError("Only simple variable assignments are supported by the native transpiler.")
                output.append(pad + "set " + node.targets[0].id + " = " + expr(node.value) + ";")
            elif isinstance(node, ast.AnnAssign):
                if not isinstance(node.target, ast.Name) or node.value is None: raise ValueError("Only initialized simple annotated assignments are supported.")
                output.append(pad + "let " + node.target.id + " = " + expr(node.value) + ";")
            elif isinstance(node, ast.AugAssign):
                if not isinstance(node.target, ast.Name): raise ValueError("Augmented assignment target must be a variable name.")
                symbol = {ast.Add: "+", ast.Sub: "-", ast.Mult: "*", ast.Div: "/", ast.Mod: "%"}.get(type(node.op))
                if symbol is None: raise ValueError("Unsupported augmented assignment operator.")
                output.append(pad + "set " + node.target.id + " = " + node.target.id + " " + symbol + " " + expr(node.value) + ";")
            elif isinstance(node, ast.Expr): output.append(pad + expr(node.value) + ";")
            elif isinstance(node, ast.Return): output.append(pad + "return" + (" " + expr(node.value) if node.value else "") + ";")
            elif isinstance(node, ast.If):
                output.append(pad + "if (" + expr(node.test) + ") {")
                output.append(block(node.body, depth + 1))
                if node.orelse:
                    output.append(pad + "}")
                    if len(node.orelse) == 1 and isinstance(node.orelse[0], ast.If):
                        nested = block(node.orelse, depth)
                        output.append(pad + "elif" + nested.lstrip()[2:])
                    else:
                        output.append(pad + "else {")
                        output.append(block(node.orelse, depth + 1))
                        output.append(pad + "}")
                else:
                    output.append(pad + "}")
            elif isinstance(node, ast.For):
                if not isinstance(node.target, ast.Name): raise ValueError("For-loop target must be a variable name.")
                output.append(pad + "for " + node.target.id + " in " + expr(node.iter) + " {")
                output.append(block(node.body, depth + 1)); output.append(pad + "}")
                if node.orelse: raise ValueError("Python for-else is not supported by the native transpiler.")
            elif isinstance(node, ast.While):
                output.append(pad + "while (" + expr(node.test) + ") {")
                output.append(block(node.body, depth + 1)); output.append(pad + "}")
                if node.orelse: raise ValueError("Python while-else is not supported by the native transpiler.")
            elif isinstance(node, ast.Break): output.append(pad + "break;")
            elif isinstance(node, ast.Continue): output.append(pad + "continue;")
            elif isinstance(node, ast.Pass): output.append(pad + ";")
            elif isinstance(node, ast.Raise):
                raised = node.exc
                if isinstance(raised, ast.Call):
                    value = expr(raised.args[0]) if raised.args else '"Python exception"'
                else:
                    value = expr(raised) if raised else '"Python exception"'
                output.append(pad + "throw " + value + ";")
            elif isinstance(node, ast.Try):
                if len(node.handlers) != 1 or node.finalbody or node.orelse: raise ValueError("Only one except handler without finally/else is supported.")
                handler = node.handlers[0]
                error_name = handler.name or "error"
                output.append(pad + "try {"); output.append(block(node.body, depth + 1)); output.append(pad + "} catch (" + error_name + ") {")
                output.append(block(handler.body, depth + 1)); output.append(pad + "}")
            elif isinstance(node, ast.FunctionDef):
                raise ValueError("Nested functions are not supported; declare helper functions at module scope.")
            elif isinstance(node, ast.ImportFrom) or isinstance(node, ast.Import):
                raise ValueError("Python imports are not allowed in native addon source; use the built-in action library.")
            else:
                raise ValueError(f"Unsupported Python statement for native transpilation: {type(node).__name__}")
        return "\n".join(output)

    functions: list[str] = []
    hooks: list[str] = []
    for node in tree.body:
        if isinstance(node, ast.FunctionDef):
            hook_decorator = None
            if node.decorator_list:
                if len(node.decorator_list) != 1 or not isinstance(node.decorator_list[0], ast.Call) or not isinstance(node.decorator_list[0].func, ast.Name) or node.decorator_list[0].func.id not in {"on_event", "on_webhook", "on_cli_command", "on_worker_tick"}:
                    raise ValueError(f"Function '{node.name}' uses unsupported decorators.")
                hook_decorator = node.decorator_list[0]
            if node.args.vararg or node.args.kwarg or node.args.kwonlyargs:
                raise ValueError(f"Function '{node.name}' uses unsupported argument forms.")
            params = [arg.arg for arg in node.args.args]
            defaults = node.args.defaults
            default_start = len(params) - len(defaults)
            rendered_params = []
            for index, name in enumerate(params):
                rendered_params.append(name + (" = " + expr(defaults[index-default_start]) if index >= default_start else ""))
            if node.name == entrypoint and (params != ["context", "payload"] or not defaults or not isinstance(defaults[-1], ast.Constant) or defaults[-1].value is not None):
                raise ValueError(f"Entrypoint '{entrypoint}' must use the signature (context, payload=None).")
            parameter_names = set(params)
            assigned_names: set[str] = set()
            for candidate in ast.walk(node):
                target = None
                if isinstance(candidate, ast.Assign) and len(candidate.targets) == 1:
                    target = candidate.targets[0]
                elif isinstance(candidate, (ast.AnnAssign, ast.AugAssign, ast.For)):
                    target = candidate.target if hasattr(candidate, "target") else candidate.target
                if isinstance(target, ast.Name):
                    assigned_names.add(target.id)
            declarations = ["    let " + name + " = null;" for name in sorted(assigned_names - parameter_names)]
            body_lines = declarations + ([block(node.body, 1)] if node.body else [])
            functions.append("fn " + node.name + "(" + ", ".join(rendered_params) + ") {\n" + "\n".join(body_lines) + "\n}")
            if hook_decorator is not None:
                hook_args = [expr(arg) for arg in hook_decorator.args]
                if len(hook_args) > 1 or hook_decorator.keywords:
                    raise ValueError(f"Hook decorator on '{node.name}' accepts at most one positional selector.")
                hook_name = hook_decorator.func.id
                hooks.append(hook_name + "(" + (hook_args[0] if hook_args else "") + ") { return " + node.name + "(context, payload); }")
        elif isinstance(node, (ast.Expr, ast.Assign, ast.AnnAssign)):
            raise ValueError("Only function declarations are allowed at Python module scope.")
        elif isinstance(node, (ast.Import, ast.ImportFrom)):
            raise ValueError("Python imports are not allowed in native addon source.")
        else:
            raise ValueError(f"Unsupported Python module statement: {type(node).__name__}")
    if not any(re.match(r"fn\s+" + re.escape(entrypoint) + r"\s*\(", item) for item in functions):
        raise ValueError(f"Python source does not define the requested entrypoint '{entrypoint}'.")
    native = "\n\n".join(functions + hooks) + "\n"
    _NativeParser(native).parse()
    return native
