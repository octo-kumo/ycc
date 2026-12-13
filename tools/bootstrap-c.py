#!/usr/bin/env python3
"""Generate GNU99 C from a Y program (bootstrap backend under construction)."""
import argparse
import pathlib
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).parent / 'bootstrap'))
from yast import dump_ast, link_std
from cgen import Generator


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=pathlib.Path)
    parser.add_argument('-o', '--output', type=pathlib.Path, required=True)
    parser.add_argument('--compiler', type=pathlib.Path, default=pathlib.Path('./ynew'))
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='ycc-cgen-') as scratch:
        compiler = args.compiler.resolve()
        directory = pathlib.Path(scratch)
        tree = dump_ast(compiler, args.source, directory)
        link_std(compiler, tree, directory)
        generated = Generator().generate(tree)
        args.output.write_text(generated)


if __name__ == '__main__':
    main()
