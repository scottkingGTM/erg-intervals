# Design audit

| Priority | Finding in the earlier plan | Resolution and verification |
| --- | --- | --- |
| High | A delayed trainer acknowledgment could arrive after pause or reconnect. | One outstanding procedure, bounded timeout, connection generation, and a blocked resume. Exercise late and out-of-order callbacks in the simulator. |
| High | Stopping the workout clock could leave a hard ERG target active. | Specify immediate local stop, explicit trainer command and unknown-load feedback. Check actual unloading during the first integrated ride. |
| High | The 20-minute test could start while ERG still controlled the load. | Require acknowledged manual control before the scored window. Disable the protocol if the trainer cannot supply it. |
| High | Ending a ramp early could produce an apparently valid FTP. | Separate exhaustion from abort. Exclude cooldown and reject interrupted efforts, inadequate coverage and ceiling-limited results. |
| Medium | Retries could duplicate rides, samples or accepted FTP results. | Require unique keys, transactional checkpoints and idempotent finalization. Exercise forced quit and retry in the app suite. |
| Medium | A public repo could expose an individual rider’s health or schedule. | Keep the public training guidance generic. Use synthetic data for examples and logs. |
| Medium | Workout prescriptions existed only in prose. | Ship versioned, machine-readable steps and a validation check for IDs, units, durations and positive targets. |

The catalog check runs today. Simulator, persistence and hardware cases above are acceptance criteria for the implementation.
