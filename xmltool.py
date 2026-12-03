#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause-Clear
# Copyright (c) 2026 Qualcomm Technologies, Inc. and/or its subsidiaries.
"""XML helpers for the Makefile.

secdata-xml  Write a rawprogram XML that programs only the secdata
             partition with a Fuse Blower image.  The partition entry is
             copied from the build's own rawprogram*.xml, which are read
             and never modified.
no-secdata   Fail if any of the rawprogram XMLs programs the secdata
             partition, whichever entry it is: qdl only looks at the
             first one before it asks for --allow-fusing.
vip-format   Print the image format a Security Profile declares for the
             VIP digest table.
"""

import argparse
import sys
from xml.parsers import expat
from xml.sax.saxutils import quoteattr


def die(msg):
    """Exit with an error message."""
    sys.exit("ERROR: " + msg)


class Element:
    """An XML element: its name, attributes, text and child elements."""

    def __init__(self, name, attrs):
        self.name = name
        self.attrs = attrs
        self.text = ""
        self.children = []

    def iter(self, name):
        """Yield the elements called name below this one, in document order."""
        for child in self.children:
            if child.name == name:
                yield child
            yield from child.iter(name)


def no_doctype(*_):
    """Refuse a document type declaration."""
    raise ValueError("it declares a DTD, which is not accepted")


def parse(path):
    """Return an Element holding the content of an XML file without a DTD.

    Entities can only be defined in a DTD, so refusing one rules out
    external entities and entity expansion.
    """
    top = Element("", {})
    stack = [top]

    def start(name, attrs):
        element = Element(name, attrs)
        stack[-1].children.append(element)
        stack.append(element)

    def end(_):
        stack.pop()

    def text(data):
        stack[-1].text += data

    parser = expat.ParserCreate()
    parser.StartDoctypeDeclHandler = no_doctype
    parser.StartElementHandler = start
    parser.EndElementHandler = end
    parser.CharacterDataHandler = text
    try:
        with open(path, "rb") as f:
            parser.ParseFile(f)
    except (OSError, expat.ExpatError, ValueError) as e:
        die(f"cannot read {path}: {e}")
    return top


def secdata_xml(args):
    """Write the XML that programs args.image into the secdata partition."""
    found = []
    for path in args.rawprogram:
        for entry in parse(path).iter("program"):
            if entry.attrs.get("label") == "secdata":
                found.append((path, entry))

    if not found:
        die("no secdata partition in " + " ".join(args.rawprogram))
    if len(found) > 1:
        die("more than one secdata partition: " + " ".join(p for p, _ in found))

    attrs = dict(found[0][1].attrs)
    attrs["filename"] = args.image
    entry = " ".join(f"{name}={quoteattr(value)}" for name, value in attrs.items())
    with open(args.out, "w", encoding="utf-8") as f:
        f.write(f'<?xml version="1.0" ?>\n<data>\n  <program {entry}/>\n</data>\n')


def no_secdata(args):
    """Fail if a secdata entry of the rawprogram XMLs has an image."""
    for path in args.rawprogram:
        for entry in parse(path).iter("program"):
            image = entry.attrs.get("filename", "").strip()
            if entry.attrs.get("label") == "secdata" and image:
                die(f"{path} programs secdata with {image}; fuse images are "
                    "flashed with 'make flash-fuse-blower' only")


def vip_format(args):
    """Print the image format of the VIP image in a Security Profile."""
    formats = set()
    for image in parse(args.profile).iter("image"):
        if image.attrs.get("id") == "VIP":
            declared = [e.text.strip() for e in image.children if e.name == "image_format"]
            formats.add(declared[0] if declared else "")

    if not formats:
        die(f"{args.profile} has no VIP image entry")
    if len(formats) > 1:
        die(f"{args.profile} declares several VIP formats: " + " ".join(sorted(formats)))
    print(formats.pop())


def main():
    """Run the subcommand given on the command line."""
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("secdata-xml")
    p.add_argument("--image", required=True, help="filename to program into secdata")
    p.add_argument("--out", required=True, help="XML file to write")
    p.add_argument("rawprogram", nargs="+", help="rawprogram XMLs of the build")
    p.set_defaults(func=secdata_xml)

    p = sub.add_parser("no-secdata")
    p.add_argument("rawprogram", nargs="+", help="rawprogram XMLs of the build")
    p.set_defaults(func=no_secdata)

    p = sub.add_parser("vip-format")
    p.add_argument("profile", help="Security Profile XML")
    p.set_defaults(func=vip_format)

    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
