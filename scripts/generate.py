#!/usr/bin/env python3
"""Generates a Swift module `Lib` with N source files and an executable `main.swift` using it.

Usage: generate.py <num_files> <out_dir>
"""
import os
import random
import sys

FIELD_TYPES = [
    "String", "String?", "Int", "Double", "Bool", "[String]", "[Int]",
    "Date", "URL?", "[String: String]", "Decimal", "UUID", "Int64?",
]

LIB_FILE = """import Foundation

public struct Model{i}: Codable, Hashable {{
{fields}
    public var kind: Kind{i}
}}

public enum Kind{i}: Codable, Hashable {{
{cases}
}}

public final class Service{i} {{
    private var cache: [String: Model{i}] = [:]

    public init() {{}}

    public func update(_ json: Data) throws -> [Model{i}] {{
        let models = try JSONDecoder().decode([Model{i}].self, from: json)
        for model in models {{
            cache[String(describing: model.{key})] = model
        }}
        return models.filter {{ $0.hashValue % {modulo} == 0 }}.sorted {{ $0.hashValue < $1.hashValue }}
    }}

    public func describe() -> String {{
        cache.values.map {{ String(describing: $0.kind) + String(describing: $0.{key}) }}.joined(separator: ",")
    }}

    public func encode() throws -> Data {{
        try JSONEncoder().encode(Array(cache.values))
    }}
}}
"""

MAIN_CALL = (
    "do {{ let s = Service{i}(); _ = try s.update(data); print(s.describe(), try s.encode().count) }}"
    " catch {{ print(error) }}\n"
)


def generate_lib_file(index, rng):
    fields = [(f"f{index}_{k}", rng.choice(FIELD_TYPES)) for k in range(rng.randint(3, 12))]
    cases = [
        f"case c{index}_{k}({rng.choice(FIELD_TYPES)}, {rng.choice(FIELD_TYPES)})"
        for k in range(rng.randint(2, 6))
    ]
    return LIB_FILE.format(
        i=index,
        fields="\n".join(f"    public var {name}: {type_}" for name, type_ in fields),
        cases="\n".join(f"    {case}" for case in cases),
        key=fields[0][0],
        modulo=index + 2,
    )


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: generate.py <num_files> <out_dir>")
    num_files, out_dir = int(sys.argv[1]), sys.argv[2]
    if num_files < 1:
        sys.exit("num_files must be at least 1")
    rng = random.Random(42)

    os.makedirs(os.path.join(out_dir, "Lib"), exist_ok=True)
    for index in range(num_files):
        with open(os.path.join(out_dir, "Lib", f"F{index}.swift"), "w") as f:
            f.write(generate_lib_file(index, rng))

    with open(os.path.join(out_dir, "main.swift"), "w") as f:
        f.write("import Foundation\nimport Lib\n\nlet data = Data(CommandLine.arguments.joined().utf8)\n")
        for index in range(num_files):
            f.write(MAIN_CALL.format(i=index))


if __name__ == "__main__":
    main()
