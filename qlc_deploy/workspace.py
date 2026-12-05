"""Prepare a local QLC+ 4 workspace using the Pi's saved DMX USB output."""

import argparse
import ipaddress
from pathlib import Path
import re
import tempfile
from xml.dom import minidom
from xml.parsers.expat import ExpatError
from xml.sax.saxutils import escape

NS = "http://www.qlcplus.org/Workspace"


def universe(document):
    root = document.documentElement
    if root.localName != "Workspace" or root.namespaceURI != NS:
        raise ValueError("Expected a QLC+ 4 Workspace XML file.")
    matches = [n for n in document.getElementsByTagNameNS(NS, "Universe")
               if n.parentNode.localName == "InputOutputMap" and n.getAttribute("ID") == "0"]
    if len(matches) != 1:
        raise ValueError("Expected exactly one Universe 1 (XML ID 0).")
    return matches[0]


def children(node, name):
    return [n for n in node.childNodes if n.nodeType == n.ELEMENT_NODE and n.localName == name]


def configure(source, pi_source, mode, interface, *, artnet_universe=None):
    """Return configured workspace bytes without changing either source."""
    doc, pi_doc = minidom.parseString(source), minidom.parseString(pi_source)
    target, pi_universe = universe(doc), universe(pi_doc)
    outputs = children(pi_universe, "Output")
    if len(outputs) != 1 or outputs[0].getAttribute("Plugin") != "DMX USB":
        raise ValueError("Pi's saved Universe 1 must have exactly one DMX USB output. Save its working configuration first.")
    for node in children(target, "Input") + children(target, "Output"):
        target.removeChild(node)
    target.setAttribute("Passthrough", "True" if mode == "development" else "False")
    if mode == "development":
        if type(artnet_universe) is not int or not 0 <= artnet_universe <= 32767:
            raise ValueError("Art-Net universe must be an integer from 0 to 32767.")
        try:
            ip = ipaddress.IPv4Address(interface)
        except ipaddress.AddressValueError as exc:
            raise ValueError(f"Art-Net needs the Pi's LAN/Wi-Fi IPv4 address, not {interface!r}.") from exc
        if ip.is_loopback or ip.is_unspecified or ip.is_multicast:
            raise ValueError("Art-Net needs the Pi's LAN/Wi-Fi IPv4 address.")
        node = doc.createElementNS(NS, "Input")
        for key, value in {"Plugin": "ArtNet", "UID": str(ip), "Line": str(artnet_universe), "Profile": "None"}.items():
            node.setAttribute(key, value)
        target.appendChild(node)
    target.appendChild(doc.importNode(outputs[0], deep=True))
    # QLC+ 4.14's in-memory web loader also collapses runs of whitespace.
    # Use character references in values so embedded CSS/JS and XML text survive both loaders.
    def preserve_whitespace(value):
        return re.sub(r"\s{2,}|[^\S ]",
                      lambda match: ''.join(f'&#{ord(char)};' for char in match.group()), value)

    def serialize(node):
        if node.nodeType == node.DOCUMENT_NODE:
            return '<?xml version="1.0" encoding="UTF-8"?>' + ''.join(serialize(n) for n in node.childNodes)
        if node.nodeType == node.TEXT_NODE and node.data.strip():
            return preserve_whitespace(escape(node.data))
        if node.nodeType != node.ELEMENT_NODE:
            return node.toxml()
        attributes = []
        for name, value in node.attributes.items():
            value = preserve_whitespace(escape(value, {'"': '&quot;'}))
            attributes.append(' ' + name + '="' + value + '"')
        start = '<' + node.tagName + ''.join(attributes)
        if not node.childNodes:
            return start + '/>'
        return start + '>' + ''.join(serialize(n) for n in node.childNodes) + '</' + node.tagName + '>'
    result = serialize(doc).encode('UTF-8')
    minidom.parseString(result)
    return result


def write_configured(target, data):
    """Replace only the configured copy, after its bytes are fully written."""
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(dir=target.parent, prefix=".qlc-workspace-", delete=False) as stream:
            temporary = Path(stream.name)
            stream.write(data)
        temporary.replace(target)
        temporary = None
    finally:
        if temporary is not None:
            temporary.unlink()


def configure_files(workspace, pi_workspace, mode, interface, output, copy_to=None, *, artnet_universe=None):
    sources = (workspace.resolve(strict=True), pi_workspace.resolve(strict=True))
    targets = [output.resolve()]
    if copy_to is not None:
        targets.append(copy_to.resolve())
    for target in targets:
        if any(target == source or (target.exists() and target.samefile(source)) for source in sources):
            raise ValueError("Configured output must not overwrite either source workspace.")

    data = configure(sources[0].read_bytes(), sources[1].read_bytes(), mode, interface, artnet_universe=artnet_universe)
    for target in targets:
        write_configured(target, data)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mode", choices=("development", "production"), required=True)
    parser.add_argument("--workspace", type=Path, required=True)
    parser.add_argument("--pi-workspace", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--copy-to", type=Path, help="Optional second copy of the configured workspace")
    parser.add_argument("--artnet-interface", help="Pi IPv4 address, required in development")
    parser.add_argument("--artnet-universe", type=int, help="Art-Net line, required in development")
    args = parser.parse_args(argv)
    if args.mode == "development" and not args.artnet_interface:
        parser.error("--artnet-interface is required in development")
    try:
        configure_files(args.workspace, args.pi_workspace, args.mode, args.artnet_interface, args.output,
                        copy_to=args.copy_to, artnet_universe=args.artnet_universe)
    except (OSError, ValueError, ExpatError) as exc:
        parser.exit(1, f"Could not configure workspace XML: {exc}\n")


if __name__ == "__main__":
    main()
