"""Helpers for the tests of the programs that are built from packages/*/src.

The programs are scripts without a .py name and import modules of other
packages, so they are loaded by path. They never run their main part here.
"""

import importlib.machinery
import importlib.util
import sys
import types
from pathlib import Path

import pytest

PACKAGES = Path(__file__).resolve().parent.parent / "packages"


@pytest.fixture
def load(monkeypatch):
    """Loads a program as a module. `modules` are stand-ins for imports."""
    monkeypatch.setattr(sys, "dont_write_bytecode", True)

    def load(path, **modules):
        for name, members in modules.items():
            parent, _, child = name.partition("__")
            package = types.ModuleType(parent)
            module = types.ModuleType(f"{parent}.{child}")
            vars(module).update(members)
            monkeypatch.setitem(sys.modules, parent, package)
            monkeypatch.setitem(sys.modules, f"{parent}.{child}", module)
        loader = importlib.machinery.SourceFileLoader("program", str(PACKAGES / path))
        module = importlib.util.module_from_spec(
            importlib.util.spec_from_loader("program", loader))
        loader.exec_module(module)
        return module

    return load


@pytest.fixture
def commands(tmp_path, monkeypatch):
    """Puts small shell programs first in the PATH."""
    directory = tmp_path / "bin"
    directory.mkdir()
    monkeypatch.setenv("PATH", str(directory), prepend=":")

    def add(name, script):
        path = directory / name
        path.write_text(f"#!/bin/sh\n{script}\n")
        path.chmod(0o755)

    return add
