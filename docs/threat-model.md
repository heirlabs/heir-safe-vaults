# Threat model notes (seed for PR-7; draft, PR-3b)

The full threat model for the auditor is PR-7. These notes record decisions from review so far.

## Activity: any observed change counts, even if later reversed
- The module compares the Safe's nonce and a hash of its owners and threshold with what it last saw. It looks at
  the Safe only when someone calls `sync`, `startRelease` or `finalizeRelease`, or the Safe checks in.
- A change undone **before** the module looks (owner added then removed, A to B to A) is not activity: the module
  compares values, and A equals A (`test_AToBToAOwnerChangeThroughAnotherModuleIsNotActivity`).
- A change the module **observes** counts, even if it is reversed afterwards. Example: an enabled module adds an
  owner, anyone calls `sync`, the owner is removed again. The release that was pending is cleared and liveness is
  reset for the full 180 days (`test_SyncCountsATransientOwnerChangeItObserves`).
- Effect: this **only delays heirs**. It never moves a release earlier, and it never lets anyone other than the
  owners or the committed heirs control the Safe. Only someone who can change owners (a threshold of owners, or an
  enabled module the owners chose) can cause it.
- Activity is stamped when the module notices it, which is always at or after the real time. That error also only
  favours the owners; the weekly relayer `sync` bounds it to about 7 days.

## App copy (for the app PR)
- "Any change we see to your vault's owners or threshold counts as activity, even if it is undone later."
- "Activity is recorded when HEIR notices it, within about a week."
