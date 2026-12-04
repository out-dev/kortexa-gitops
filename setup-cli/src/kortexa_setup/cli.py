import os
import subprocess
from typing import Annotated

import typer

from . import operations as ops


app = typer.Typer(help="Set up and manage kortexa-gitops.", pretty_exceptions_enable=False)


@app.callback(invoke_without_command=True)
def root(
    ctx: typer.Context,
    environment: Annotated[ops.Server | None, typer.Option(
        envvar="KORTEXA_ENVIRONMENT", help="Select the Hetzner server by name."
    )] = None,
):
    if environment:
        os.environ["KORTEXA_ENVIRONMENT"] = environment
    if ctx.invoked_subcommand is None:
        typer.echo(ctx.get_help())


@app.command("help", hidden=True)
def show_help(ctx: typer.Context):
    typer.echo(ctx.parent.get_help())


def main():
    try:
        app(prog_name="kortexa-gitops-setup")
    except subprocess.CalledProcessError as error:
        typer.echo(f"{error.cmd[0]} exited with status {error.returncode}", err=True)
        return error.returncode
    except (OSError, ValueError) as error:
        typer.echo(str(error), err=True)
        return 1
