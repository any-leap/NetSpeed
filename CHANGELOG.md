# Changelog

## Unreleased

- Redesign the dropdown as a panel. Mainland and overseas latency share one chart and scale; download and upload are mirrored around one axis; CPU, memory, traffic and watched processes are tabs instead of one long list. Quitting a process now asks for confirmation in place. Memory breakdown and quota totals moved to tooltips.
- Add **memory alerts**: a window that stays on screen until dismissed, listing the biggest processes with their PID, size and a Quit button. It appears as soon as a single process exceeds physical RAM, when swap in use stays above a threshold for one minute (default: half of physical RAM, adjustable in Settings), or when kernel memory pressure turns critical. The alert names the biggest memory users, merged by program name and measured by footprint, so many instances of one program that have been swapped out are no longer hidden. It repeats every 30 minutes until swap eases.
- CPU alerts are now silent and wait for 5 minutes of sustained load by default (was 30 seconds), so routine builds no longer drown out memory alerts. A duration already changed in Settings is kept.
- Show swap usage and kernel memory pressure in the Memory section of the menu.
- Rank the top memory processes in the menu by footprint instead of resident size, matching Activity Monitor and the memory alerts. Processes whose memory has been compressed or swapped out now show their real size.
- Add a separate **Keep Running with Lid Closed** menu switch. It requires macOS administrator authorization and disables system sleep globally for up to two hours. The session restores sleep when stopped, when NetSpeed exits, or when battery power falls to 20%.
- Add **Restore System Sleep** for settings left behind after an interrupted session. Sudden power loss or forcibly killing the privileged watchdog may require this recovery action after restart.
- Clarify that the existing caffeine switch prevents idle sleep only; it does not prevent sleep when the lid closes.

Closed-lid operation continues to consume power and generate heat. Keep the Mac ventilated. Preventing sleep cannot preserve a network connection when Wi-Fi coverage is lost.
