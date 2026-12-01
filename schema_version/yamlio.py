"""Read and write the table-definition YAML this project emits.

The subset is intentional: double-quoted strings, booleans, null, integers,
lists, and maps. It is enough for the table files and does not need PyYAML.
"""

from __future__ import annotations

import json
from typing import Any


def dumps(value: Any) -> str:
    lines: list[str] = []
    _dump(value, lines, 0)
    return "\n".join(lines) + "\n"


def loads(text: str) -> Any:
    raw_lines = text.splitlines()
    lines = [line.rstrip() for line in raw_lines if line.strip() != ""]
    if not lines:
        raise ValueError("Table file is empty.")
    parser = _Parser(lines)
    value = parser.parse_value(0)
    if parser.i != len(lines):
        raise ValueError(f"Unexpected content at line {parser.i + 1}.")
    return value


def _dump(value: Any, lines: list[str], indent: int) -> None:
    pad = " " * indent
    if isinstance(value, dict):
        if not value:
            raise ValueError("Empty maps are not used in table files.")
        for key, item in value.items():
            prefix = pad
            if isinstance(item, dict):
                lines.append(f"{prefix}{key}:")
                _dump(item, lines, indent + 2)
            elif isinstance(item, list):
                if not item:
                    lines.append(f"{prefix}{key}: []")
                else:
                    lines.append(f"{prefix}{key}:")
                    _dump_list(item, lines, indent + 2)
            else:
                lines.append(f"{prefix}{key}: {_scalar(item)}")
        return
    raise TypeError(f"Cannot dump {type(value).__name__} at this position.")


def _dump_list(items: list[Any], lines: list[str], indent: int) -> None:
    pad = " " * indent
    for item in items:
        if isinstance(item, dict):
            keys = list(item.items())
            first_key, first_value = keys[0]
            if isinstance(first_value, (dict, list)):
                lines.append(f"{pad}- {first_key}:")
                if isinstance(first_value, list):
                    if first_value:
                        _dump_list(first_value, lines, indent + 4)
                    else:
                        lines[-1] = f"{pad}- {first_key}: []"
                else:
                    _dump(first_value, lines, indent + 4)
            else:
                lines.append(f"{pad}- {first_key}: {_scalar(first_value)}")
            for key, child in keys[1:]:
                child_pad = " " * (indent + 2)
                if isinstance(child, dict):
                    lines.append(f"{child_pad}{key}:")
                    _dump(child, lines, indent + 4)
                elif isinstance(child, list):
                    if not child:
                        lines.append(f"{child_pad}{key}: []")
                    else:
                        lines.append(f"{child_pad}{key}:")
                        _dump_list(child, lines, indent + 4)
                else:
                    lines.append(f"{child_pad}{key}: {_scalar(child)}")
        else:
            lines.append(f"{pad}- {_scalar(item)}")


def _scalar(value: Any) -> str:
    if value is None:
        return "null"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int) and not isinstance(value, bool):
        return str(value)
    if isinstance(value, str):
        return json.dumps(value, ensure_ascii=False)
    raise TypeError(f"Cannot encode {type(value).__name__}.")


class _Parser:
    def __init__(self, lines: list[str]) -> None:
        self.lines = lines
        self.i = 0

    def parse_value(self, indent: int) -> Any:
        line = self._peek()
        if line is None:
            raise ValueError("Expected a value.")
        if _indent(line) != indent:
            raise ValueError(f"Expected indent {indent}.")
        if line.lstrip().startswith("- "):
            return self._parse_list(indent)
        return self._parse_dict(indent)

    def _parse_dict(self, indent: int) -> dict[str, Any]:
        result: dict[str, Any] = {}
        while True:
            line = self._peek()
            if line is None or _indent(line) < indent:
                break
            if _indent(line) != indent or line.lstrip().startswith("- "):
                break
            key, rest = _split_key(line.strip())
            self.i += 1
            result[key] = self._value_after_key(rest, indent)
        if not result:
            raise ValueError("Expected a map.")
        return result

    def _parse_list(self, indent: int) -> list[Any]:
        items: list[Any] = []
        while True:
            line = self._peek()
            if line is None or _indent(line) < indent:
                break
            stripped = line.strip()
            if _indent(line) != indent or not stripped.startswith("- "):
                break
            rest = stripped[2:]
            self.i += 1
            if rest == "":
                items.append(self.parse_value(indent + 2))
            elif rest.startswith('"') or rest in {"null", "true", "false"} or _is_int(rest):
                items.append(_parse_scalar(rest))
            else:
                key, value = _split_key(rest)
                item: dict[str, Any] = {}
                item[key] = self._value_after_key(value, indent)
                extra = self._parse_dict(indent + 2) if self._dict_continues(indent + 2) else {}
                item.update(extra)
                items.append(item)
        return items

    def _value_after_key(self, rest: str, indent: int) -> Any:
        if rest == "":
            return self.parse_value(indent + 2)
        if rest == "[]":
            return []
        return _parse_scalar(rest)

    def _dict_continues(self, indent: int) -> bool:
        line = self._peek()
        if line is None or _indent(line) != indent:
            return False
        return not line.lstrip().startswith("- ")

    def _peek(self) -> str | None:
        if self.i >= len(self.lines):
            return None
        return self.lines[self.i]


def _indent(line: str) -> int:
    return len(line) - len(line.lstrip(" "))


def _split_key(text: str) -> tuple[str, str]:
    if ":" not in text:
        raise ValueError(f"Expected key: value, found {text!r}.")
    key, rest = text.split(":", 1)
    return key.strip(), rest.strip()


def _parse_scalar(text: str) -> Any:
    if text == "null":
        return None
    if text == "true":
        return True
    if text == "false":
        return False
    if _is_int(text):
        return int(text)
    if text.startswith('"'):
        return json.loads(text)
    return text


def _is_int(text: str) -> bool:
    return text.isdigit() or (text.startswith("-") and text[1:].isdigit())
