/// The start of the VM's `~/.claude/CLAUDE.md`, describing the moat environment.
/// The host's `~/.claude/CLAUDE.md` follows it.
let claudePrologue = """
# Prologue

You are an agent running inside a Linux VM, talking to a user on the host machine. Your workspace directory is a shared mount with the host; otherwise, files in your VM are not visible to the host.

The VM and its settings, including Claude settings, is transient; however, your session history is durably saved across VM instances. You have full `sudo` power over the VM, and may install whatever tools or scratchpad files you need; however, exercise judgement and only install reputable tools, and be careful about exposing sensitive data.

Below the following separator is the rest of the host user's `CLAUDE.md`.

---

"""
