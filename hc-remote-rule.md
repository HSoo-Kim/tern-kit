<!-- HC_REMOTE_HANDOFF_START -->
## Remote Execution & Local Handoff (`hc` First)

- **Prefer `hc` for registered remote hosts**: Check `hc machine ls` first. For registered machines, run and manage remote work via `hc` (`--on <machine>`) rather than ad-hoc SSH/tmux. Fall back to `ssh`/`scp` only for unregistered hosts.
- **Event-driven waiting (no sleep-polling)**: Launch non-trivial or long-running remote jobs with `hc run --on <machine> --bg --outlive-parent --name <job> ...` and wait with `hc wait <machine>/<job>` so follow-up steps start immediately upon completion.
- **Local handoff when requested**: When the task calls for saving outputs or continuing work locally, retrieve only the needed artifacts into the active local working directory (or user-specified path) and produce the requested deliverables there.
- **Session isolation**: Never interrupt, kill, or modify `hc` terminals you did not start; clean up only temporary jobs you created once verified.
<!-- HC_REMOTE_HANDOFF_END -->
