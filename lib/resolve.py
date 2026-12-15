#!/usr/bin/env python3
"""Resolve system.toml into validated build variables."""

import argparse
import os
import re
import shlex
import subprocess
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

DEFAULT_BASE = "quay.io/fedora/fedora-bootc:latest"
DEFAULT_CHANNEL = "latest"


def fail(msg):
    print(f"assembly error: {msg}", file=sys.stderr)
    raise SystemExit(2)


def load(rel):
    try:
        with open(ROOT / rel, "rb") as f:
            return tomllib.load(f)
    except (OSError, tomllib.TOMLDecodeError) as exc:
        fail(f"cannot load {rel}: {exc}")


def git_owner():
    try:
        url = subprocess.run(
            ["git", "-C", str(ROOT), "remote", "get-url", "origin"],
            capture_output=True,
            text=True,
            check=True,
        ).stdout.strip()
    except (subprocess.CalledProcessError, FileNotFoundError):
        return None

    match = re.search(r"[:/]([^/:]+)/([^/]+?)(?:\.git)?$", url)
    return match.group(1) if match else None


def valid_reference(value):
    return (
        isinstance(value, str)
        and bool(value.strip())
        and not any(char.isspace() for char in value)
    )


def valid_string_list(value):
    return (
        isinstance(value, list)
        and all(isinstance(item, str) and item for item in value)
    )


def check(system, architectures, drivers, desktops, components, kernels, imes):
    """Validate every configured machine; return human-readable summary lines."""

    problems = []
    lines = []
    image_names = {}

    machines = system.get("machines", {})
    if not isinstance(machines, dict) or not machines:
        fail("system.toml has no [machines.*] block")

    default = system.get("default", {})
    default_machine = default.get("machine") if isinstance(default, dict) else None

    if not isinstance(default_machine, str) or default_machine not in machines:
        problems.append(f"default machine {default_machine!r} does not exist")

    for name, machine in machines.items():
        if not re.fullmatch(r"[a-z0-9][a-z0-9._-]*", name):
            problems.append(
                f"{name}: machine name must be a lowercase image suffix "
                "(letters, digits, dots, underscores, hyphens)"
            )
        if not isinstance(machine, dict):
            problems.append(f"{name}: machine configuration must be a table")
            continue

        image = f"fedora-atomic-{name}"
        previous = image_names.get(image)
        if previous is not None:
            problems.append(
                f"{name}: image {image!r} is already used "
                f"by machine {previous!r}"
            )
        else:
            image_names[image] = name

        base = machine.get("base", DEFAULT_BASE)
        channel = machine.get("channel", DEFAULT_CHANNEL)

        if not valid_reference(base):
            problems.append(f"{name}: base must be a non-empty image reference")
        if not isinstance(channel, str) or not re.fullmatch(
            r"[a-z0-9][a-z0-9._-]*", channel
        ):
            problems.append(
                f"{name}: channel must contain lowercase letters, "
                "numbers, dots, underscores or hyphens"
            )

        cuda = machine.get("cuda", False)
        if not isinstance(cuda, bool):
            problems.append(f"{name}: cuda must be a boolean")

        arch_name = machine.get("architecture")
        arch = (
            architectures.get(arch_name)
            if isinstance(arch_name, str)
            else None
        )
        if not isinstance(arch, dict):
            problems.append(
                f"{name}: architecture={arch_name!r} is not in "
                "catalog/architectures.toml"
            )
        else:
            platform = arch.get("container_platform")
            if not isinstance(platform, str) or not re.fullmatch(
                r"linux/[a-z0-9_]+", platform
            ):
                problems.append(f"{name}: invalid container_platform for {arch_name}")

        driver_name = machine.get("driver")
        driver = (
            drivers.get(driver_name)
            if isinstance(driver_name, str)
            else None
        )
        if not isinstance(driver, dict):
            problems.append(
                f"{name}: driver={driver_name!r} is not in catalog/driver.toml"
            )
        else:
            driver_kind = driver.get("kind", "none")
            if driver_kind not in ("none", "nvidia"):
                problems.append(f"{name}: unsupported driver kind {driver_kind!r}")
            if not valid_string_list(driver.get("packages", [])):
                problems.append(
                    f"{name}: driver packages must be a list of non-empty strings"
                )
            firmware = driver.get("firmware", "keep")
            if firmware not in ("keep", "drop"):
                problems.append(f"{name}: driver firmware must be 'keep' or 'drop'")
            require_closed = driver.get("require_closed", False)
            if not isinstance(require_closed, bool):
                problems.append(f"{name}: driver require_closed must be a boolean")
            if driver_kind == "nvidia":
                akmod = driver.get("akmod")
                if not isinstance(akmod, str) or not akmod:
                    problems.append(f"{name}: NVIDIA driver requires a valid akmod package")
            if cuda is True:
                if driver_kind != "nvidia":
                    problems.append(f"{name}: cuda only applies to an nvidia driver")
                cuda_package = driver.get("cuda_package")
                if not isinstance(cuda_package, str) or not cuda_package:
                    problems.append(f"{name}: cuda requires a valid driver cuda_package")

        kernel_name = machine.get("kernel", "stock")
        kernel = (
            kernels.get(kernel_name)
            if isinstance(kernel_name, str)
            else None
        )
        if not isinstance(kernel, dict):
            problems.append(
                f"{name}: kernel={kernel_name!r} is not in catalog/kernel.toml"
            )
        else:
            kernel_kind = kernel.get("kind", "stock")
            if kernel_kind not in ("stock", "ogc"):
                problems.append(f"{name}: unsupported kernel kind {kernel_kind!r}")
            if kernel_kind == "ogc" and not valid_reference(
                kernel.get("image_template", "")
            ):
                problems.append(f"{name}: kernel {kernel_name!r} needs a valid image_template")

        desktop_name = machine.get("desktop")
        desktop = (
            desktops.get(desktop_name)
            if isinstance(desktop_name, str)
            else None
        )
        if not isinstance(desktop, dict):
            problems.append(
                f"{name}: desktop={desktop_name!r} is not in catalog/desktop.toml"
            )
        else:
            for field in ("groups", "packages", "remove"):
                if not valid_string_list(desktop.get(field, [])):
                    problems.append(
                        f"{name}: desktop {field} must be a list of non-empty strings"
                    )
            selected = desktop.get("components", [])
            if not valid_string_list(selected):
                problems.append(f"{name}: desktop components must be a list of non-empty strings")
            else:
                for component_name in selected:
                    component = components.get(component_name)
                    if not isinstance(component, dict):
                        problems.append(
                            f"{name}: component {component_name!r} is not in "
                            "catalog/components.toml"
                        )
                        continue
                    if not valid_string_list(component.get("packages", [])):
                        problems.append(
                            f"{name}: component {component_name!r} must list "
                            "at least one package"
                        )
            if not desktop.get("groups") and not desktop.get("packages"):
                problems.append(f"{name}: desktop {desktop_name!r} needs groups or packages")

        ime_name = machine.get("ime")
        ime = (
            imes.get(ime_name)
            if isinstance(ime_name, str)
            else None
        )
        if not isinstance(ime, dict):
            problems.append(
                f"{name}: ime={ime_name!r} is not in catalog/ime.toml"
            )
        elif not valid_string_list(ime.get("packages", [])):
            problems.append(
                f"{name}: ime packages must be a list of non-empty strings"
            )

        if (
            isinstance(driver, dict)
            and isinstance(desktop, dict)
            and isinstance(arch, dict)
        ):
            groups = desktop.get("groups", [])
            packages = desktop.get("packages", [])
            selected = desktop.get("components", [])
            extra = " +cuda" if cuda is True else ""
            lines.append(
                f"{name}: {arch_name} {arch['container_platform']} | "
                f"{image} = {desktop_name} {len(groups)} groups + "
                f"{len(packages)} packages + {len(selected)} components + "
                f"{driver_name}{extra} | {channel} | {base}"
            )

    if problems:
        fail("; ".join(problems))

    return lines


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--machine")
    parser.add_argument("--owner")
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--format", choices=("shell", "nul"), default="shell")
    args = parser.parse_args()

    system = load("system.toml")
    architectures = load("catalog/architectures.toml")
    drivers = load("catalog/driver.toml")
    desktops = load("catalog/desktop.toml")
    components = load("catalog/components.toml")
    kernels = load("catalog/kernel.toml")
    imes = load("catalog/ime.toml")

    lines = check(
        system, architectures, drivers, desktops, components, kernels, imes
    )

    if args.check:
        print(
            f"OK: {len(lines)} machine(s), "
            f"{len(architectures)} architecture(s), "
            f"{len(drivers)} driver(s), {len(desktops)} desktop(s), "
            f"{len(components)} component(s), {len(kernels)} kernel(s), "
            f"{len(imes)} ime(s)"
        )
        for line in lines:
            print("  " + line)
        return

    default = system.get("default", {})
    machine_name = args.machine or (
        default.get("machine") if isinstance(default, dict) else None
    )
    if not isinstance(machine_name, str) or machine_name not in system["machines"]:
        fail(
            f"machine {machine_name!r} does not exist "
            f"(have: {', '.join(system['machines'])})"
        )

    machine = system["machines"][machine_name]
    architecture = architectures[machine["architecture"]]
    driver = drivers[machine["driver"]]
    desktop = desktops[machine["desktop"]]
    kernel = kernels[machine.get("kernel", "stock")]
    ime = imes[machine["ime"]]

    owner = (
        args.owner
        or os.environ.get("GITHUB_REPOSITORY_OWNER")
        or git_owner()
        or "local"
    ).lower()
    if not re.fullmatch(r"[a-z0-9][a-z0-9._-]*", owner):
        fail(f"invalid registry owner: {owner!r}")

    kind = driver.get("kind", "none")
    cuda = machine.get("cuda", False)
    if cuda and kind != "nvidia":
        fail(f"{machine_name}: cuda only applies to an nvidia driver")

    driver_packages = list(driver.get("packages", []))
    if cuda:
        driver_packages.append(driver["cuda_package"])

    component_packages = []
    seen = set()
    for component_name in desktop.get("components", []):
        component = components.get(component_name)
        if not isinstance(component, dict):
            fail(f"component {component_name!r} is not in catalog/components.toml")
        for package in component.get("packages", []):
            if package not in seen:
                seen.add(package)
                component_packages.append(package)

    ime_packages = list(ime.get("packages", []))

    values = {
        "MACHINE": machine_name,
        "OWNER": owner,
        "IMAGE_NAME": f"fedora-atomic-{machine_name}",
        "IMAGE": f"ghcr.io/{owner}/fedora-atomic-{machine_name}",
        "BASE": machine.get("base", DEFAULT_BASE),
        "CHANNEL": machine.get("channel", DEFAULT_CHANNEL),
        "ARCHITECTURE": machine["architecture"],
        "PLATFORM": architecture["container_platform"],
        "FEDORA_ARCH": architecture.get("fedora_arch", ""),
        "DESKTOP": machine["desktop"],
        "IME": machine["ime"],
        "IME_PACKAGES": " ".join(ime_packages),
        "DESKTOP_GROUPS": " ".join("@" + g for g in desktop.get("groups", [])),
        "PACKAGES": " ".join(desktop.get("packages", [])),
        "COMPONENT_PACKAGES": " ".join(component_packages),
        "REMOVE": " ".join(desktop.get("remove", [])),
        "DRIVER": machine["driver"],
        "DRIVER_KIND": kind,
        "DRIVER_AKMOD": driver.get("akmod", ""),
        "DRIVER_PKGS": " ".join(driver_packages),
        "DRIVER_FIRMWARE": driver.get("firmware", "keep"),
        "DRIVER_CLOSED": "1" if driver.get("require_closed") else "0",
        "KERNEL": machine.get("kernel", "stock"),
        "KERNEL_KIND": kernel.get("kind", "stock"),
        "KERNEL_IMAGE_TEMPLATE": kernel.get("image_template", ""),
    }

    if args.format == "nul":
        for key, value in values.items():
            sys.stdout.buffer.write(
                key.encode() + b"\0" + str(value).encode() + b"\0"
            )
    else:
        for key, value in values.items():
            print(f"{key}={shlex.quote(str(value))}")


if __name__ == "__main__":
    main()
