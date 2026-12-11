Before you open a pull request for a code change, do both of these, and put what they found in the PR body.

1. Prove the change on the real artifact. Run the actual thing the change affects: drive the page in a real browser, run the real command or script, call the real endpoint. Passing unit tests do not count as this proof. If the project has a skill or script for launching the app, use it. If the real artifact cannot be run, say so in the PR body and name what was left unproven.

2. Have a fresh agent attack the whole branch. Start a new subagent that has not seen your reasoning. Give it the issue and the branch's diff against the base, not your conclusions, and tell it to find ways the change is wrong or incomplete: inputs, states and paths that break it, and requirements of the issue it misses. Fix what it finds that is real. If a fix round changed more than a few lines, run a fresh attack again on the new state, because fixes can weaken what was already right.

Skip both for a change that touches only docs, comments or config text with no behaviour.
