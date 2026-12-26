# RAMAX --- Lex OS Resource-Aware Memory Management

## Master Design Specification

**Project:** Lex OS\
**Subsystem:** RAMAX\
**Executable:** `ramax.le`\
**Document type:** Master architecture and product specification\
**Status:** Concept specification --- proposed, not yet implemented\
**Version:** 0.1\
**Last updated:** 21 December 2026

------------------------------------------------------------------------

## 1. Executive summary

**RAMAX means RAM + MAX.** It is Lex OS's system-wide
resource-management policy and execution-control subsystem.

RAMAX exists to prevent applications and background services from
retaining memory and consuming resources when their work is not
currently needed. An application being installed, previously opened, or
still visible on the desktop does not automatically entitle every
process, worker, helper, updater, preloader, extension, or background
component belonging to it to remain active.

RAMAX manages resources at the operating-system level. It should work
with ordinary applications, including applications that were not
specifically written for Lex OS or RAMAX. Application cooperation may
improve state restoration and task-level control, but it must not be a
requirement for basic process supervision.

The central principle is:

> **Resources are granted for work that is needed now. When that work is
> no longer needed, its unnecessary execution is stopped and its
> resources are reclaimed.**

RAMAX is not simply a task killer. It is a policy engine that combines
process tracking, memory-pressure response, dependency awareness,
idle-work detection, startup control, event-triggered execution windows,
and safe process lifecycle operations.

RAMAX must distinguish between: - an application window that the user is
actively using; - background work that is still performing a useful
task; - an idle worker that can be stopped; - an essential system
service; - an event-triggered task with a fixed execution window; - and
a process that cannot safely be stopped without affecting another
component.

The system must remain predictable. RAMAX must not randomly terminate
processes, break shared dependencies, corrupt filesystems, or assume
that zero CPU usage means a process is unnecessary.

------------------------------------------------------------------------

## 2. Goals

### 2.1 Primary goals

1.  Reduce unnecessary RAM consumption across the desktop session.
2.  Stop unnecessary background work even when its parent application
    remains open.
3.  Make startup applications demand-driven wherever possible.
4.  Begin memory reclamation when total RAM use exceeds the configured
    50% trigger.
5.  Enforce time-bounded execution for designated event-triggered tasks.
6.  Provide a restricted lock-screen operating mode with a 5%
    resource/power budget target.
7.  Restore applications and services when the user or system needs them
    again.
8.  Work with unmodified third-party applications wherever OS-level
    process controls permit.
9.  Protect critical services and active user work.
10. Keep RAMAX itself lightweight.

### 2.2 Non-goals

RAMAX is not intended to: - replace the kernel's scheduler or memory
manager; - blindly kill every process with low CPU usage; - terminate an
entire application merely because its window is not focused; - guarantee
that an application can resume exactly where it left off; - guarantee
completion of a task that has a strict execution deadline; - require
every third-party developer to add RAMAX-specific code; - treat every
background process as useless; - or claim that a fixed percentage of RAM
use is inherently bad on every hardware configuration.

The kernel remains responsible for enforcing process, memory,
scheduling, and isolation primitives. RAMAX decides policy and asks the
kernel to perform supported operations.

------------------------------------------------------------------------

## 3. Core terminology

  -----------------------------------------------------------------------
  Term                                Meaning
  ----------------------------------- -----------------------------------
  Application                         A user-facing program, such as a
                                      browser or editor.

  Process                             An OS execution unit with its own
                                      process identity and resources.

  Thread                              An execution path inside a process.

  Worker                              A process or thread performing
                                      supporting work for an application.

  Background task                     Work that does not currently
                                      require direct user interaction.

  Idle task                           Work that has no current demand and
                                      is eligible for suspension or
                                      termination.

  Event-triggered task                Work launched because a defined
                                      system or user event occurred.

  Execution window                    The maximum time a designated task
                                      is permitted to run after
                                      activation.

  Critical service                    A service whose loss would
                                      compromise system operation,
                                      security, or recovery.

  Process Registry                    RAMAX's current record of
                                      processes, roles, dependencies, and
                                      policies.

  Checkpoint                          Saved state that may allow a task
                                      or application to recover after it
                                      is stopped.

  Unload                              Stop a process and release its
                                      process-owned resources. This is
                                      not the same as safely unloading a
                                      kernel driver.

  Suspend                             Pause execution while retaining
                                      enough state and resources for
                                      later resumption.

  Reclaim                             Recover memory or other resources
                                      from caches, idle workers, or
                                      terminated processes.
  -----------------------------------------------------------------------

**Important:** In this specification, "unload an application process"
means terminate the user-space process through supported OS mechanisms.
It does not mean forcibly removing arbitrary code or a kernel driver
from memory.

------------------------------------------------------------------------

## 4. Design principles

### 4.1 RAM belongs to the system's active work

Applications do not receive permanent background residency simply
because they request it. RAMAX evaluates whether their work is needed
and whether its resource use is justified.

### 4.2 Keep the useful foreground; remove unnecessary background work

An application may remain open while its unused workers are stopped. For
example, a browser window and current tab may remain active while an
unused preloader or idle helper process is terminated.

### 4.3 Prefer task-level control, but respect process boundaries

The OS can independently manage a worker only when it is a separately
controllable process or service, or when the application exposes a safe
task-control interface. RAMAX must not kill arbitrary threads inside a
process: doing so can corrupt internal state or violate application
invariants.

If a background task shares one process with the visible application,
RAMAX must use a safe process-wide policy, an application-supported
mechanism, or leave that process alone. It must not pretend it can
safely remove one arbitrary internal task.

### 4.4 Dependencies matter

A process may be idle but still provide a service required by another
active process. RAMAX must track dependencies and shared consumers
before stopping it.

### 4.5 Save state where possible; do not promise impossible recovery

RAMAX may request or create checkpoints when supported. It cannot
guarantee recovery of unsaved application state from an uncooperative
application. Process termination can interrupt uploads, downloads,
writes, and other operations.

### 4.6 Policy is separate from enforcement

RAMAX chooses what should happen. The kernel and system services enforce
the action. This separation keeps the design auditable and avoids giving
a user-space policy engine unsafe powers over memory or process
internals.

------------------------------------------------------------------------

## 5. High-level architecture

``` text
                    User / System / Device Events
                                |
                                v
                         eventman.le
                     Event detection and dispatch
                                |
                                v
                           ramax.le
                 RAMAX policy and decision engine
                                |
          +---------------------+----------------------+
          |                     |                      |
          v                     v                      v
   Process Registry       Idle Detector        Policy Engine
   Identity and roles     Activity signals      RAM / time / mode
          |                     |                      |
          +---------------------+----------------------+
                                |
                                v
                      Dependency Manager
                 Active consumers and service graph
                                |
                                v
                     Lifecycle Controller
               Start / keep / suspend / terminate
                                |
                                v
                        taskmanager.le
                Process lifecycle and time limits
                                |
                                v
                         Lex OS Kernel
              Scheduler / memory / process primitives
```

Supporting services: - **Memory Manager:** supplies memory statistics
and performs memory allocation and reclamation. - **Power Manager:**
coordinates desktop, lock-screen, sleep, and wake transitions. -
**Storage Manager:** protects filesystem consistency and coordinates
supported flush/checkpoint operations. - **Security Manager:** verifies
permissions and policy authority. - **Application Launcher:** starts
applications and startup entries. - **Notification/Event Service:**
delivers permitted background notifications without requiring a full
application UI.

### 5.1 `ramax.le`

The main RAMAX executable. It evaluates system state, applies resource
policy, and coordinates the RAMAX subsystems.

Responsibilities: - maintain or query the Process Registry; - evaluate
RAM pressure; - identify eligible idle work; - apply startup and
execution-window policy; - consult dependency information; - issue
lifecycle requests to `taskmanager.le`; - record decisions and
reasons; - and respond to desktop, lock, unlock, sleep, wake, and
application-launch events.

RAMAX should be a small, long-running system service. It must not become
a significant source of memory pressure itself.

### 5.2 `eventman.le`

The event dispatcher. It detects and distributes events such as: -
system boot; - desktop ready; - application launch and exit; - user lock
and unlock; - sleep entry and wake; - network availability changes; -
device connection and disconnection; - configured backup triggers; - and
scheduled maintenance events.

`eventman.le` identifies that an event occurred. It does not
independently decide that every associated application may run forever.
RAMAX and the task manager apply the relevant policy.

### 5.3 `taskmanager.le`

The process lifecycle supervisor.

Responsibilities: - start and stop processes through supported OS
interfaces; - track process identity and lifetime; - enforce fixed
execution windows for designated tasks; - request suspension or
termination; - coordinate process restart; - report lifecycle results to
RAMAX; - and prevent duplicate launches where a single instance is
required.

RAMAX makes resource-policy decisions; `taskmanager.le` performs and
verifies process-lifecycle actions.

### 5.4 Memory Manager

The Memory Manager remains the authoritative source for memory
statistics and memory reclamation primitives. RAMAX must not invent
memory figures or directly manipulate physical memory.

### 5.5 Power Manager

The Power Manager coordinates power-state transitions. RAMAX supplies
the lock-screen and resource policies; the Power Manager controls the
actual hardware and platform power transition.

------------------------------------------------------------------------

## 6. Process classification

Every process should have a RAMAX classification. Classification can be
supplied by trusted OS metadata, service manifests, package metadata,
application declarations, and observed behaviour. Untrusted application
claims must not override system policy.

  -----------------------------------------------------------------------
  Class                   Name                    Default policy
  ----------------------- ----------------------- -----------------------
  P0                      Critical                Protected; remains
                                                  available while the
                                                  system needs it.

  P1                      Essential               Kept while its system
                                                  function or an active
                                                  dependency requires it.

  P2                      User-active             Kept while serving
                                                  active user work.

  P3                      Background              Eligible for suspension
                                                  or termination when no
                                                  longer needed.

  P4                      Disposable              First candidates for
                                                  reclamation; recreated
                                                  when required.
  -----------------------------------------------------------------------

### 6.1 P0 --- Critical

Examples: - kernel and scheduler; - core memory-management facilities; -
process and isolation enforcement; - essential security and
authentication; - core storage and filesystem facilities; - minimal
power-state coordination; - the minimum event and lifecycle
infrastructure required for recovery.

A user-space executable such as `ramax.le` must not be treated as
equivalent to a kernel primitive. If RAMAX itself fails, the OS must
retain a safe fallback policy rather than losing control of all
processes.

### 6.2 P1 --- Essential

Examples, depending on the system configuration: - core network
management; - display and input infrastructure; - device-management
services; - audio core when active audio devices or applications need
it; - notification delivery; - essential system session services.

These services may be demand-started if the architecture supports it.
"Essential" does not automatically mean every related UI or helper must
remain loaded.

### 6.3 P2 --- User-active

Examples: - the active application; - the current browser tab's required
process; - a document editor with an open document; - an active audio or
video playback task; - an active file copy; - a user-requested
download; - an application currently receiving input or presenting
output.

A foreground window is strong evidence of user relevance, but focus
alone is not the only signal. A background music player can still be
performing active user-requested work.

### 6.4 P3 --- Background

Examples: - unused application helpers; - background preloading; - idle
browser workers; - nonessential synchronization helpers; - application
update checkers; - background indexing; - widget engines when no widgets
are being used; - optional telemetry; - idle game launchers.

P3 processes are eligible for RAMAX control. Eligibility does not mean
they are always terminated immediately; RAM pressure, task activity,
dependencies, and policy determine the action.

### 6.5 P4 --- Disposable

Examples: - regenerable thumbnail workers; - temporary caches; -
speculative prefetch workers; - abandoned temporary conversion
processes; - expendable indexing batches.

These are preferred reclamation candidates, provided their work is safe
to discard or restart.

------------------------------------------------------------------------

## 7. Startup application management

RAMAX must not treat every configured startup entry as an instruction to
launch immediately during boot.

Startup entries should be classified into three broad groups:

### 7.1 Essential startup

Starts during boot because the system requires it.

Examples: - core security and authentication; - required device and
storage services; - core display/input dependencies; - minimum system
event and process-lifecycle services.

### 7.2 User-requested startup

Starts after the desktop is ready, in a controlled sequence.

Examples: - an application the user explicitly configured to open at
login; - a user-selected desktop utility; - a preferred communication
application, if the user wants it available at sign-in.

RAMAX should avoid launching every user startup item simultaneously.
Startup ordering and concurrency limits should prevent a boot-time
resource spike.

### 7.3 Event-triggered startup

Does not start merely because the user signed in. It starts when a
defined event or user action requires it.

Examples: - cloud synchronization when a configured sync event occurs; -
printer support when a print operation is requested; - a game launcher
when the user opens a game; - an updater when an approved maintenance
event occurs; - optional device-control software when its feature is
requested.

The user must be able to inspect, change, and disable nonessential
startup policies.

------------------------------------------------------------------------

## 8. RAM pressure policy

### 8.1 Initial trigger

The initial design trigger is:

**When total system RAM usage exceeds 50%, RAMAX begins
memory-management evaluation and reclamation.**

This is a policy trigger, not a claim that every system must remain
below 50% at all times. Operating systems legitimately use memory for
caches and other reclaimable purposes. RAMAX must distinguish useful
cache from non-reclaimable active memory.

### 8.2 Proposed initial response bands

These are starting policy values for testing, not immutable kernel
constants.

  -----------------------------------------------------------------------
  Total RAM use                       RAMAX response
  ----------------------------------- -----------------------------------
  Below 50%                           Normal policy; continue tracking
                                      and demand-based cleanup.

  50--65%                             Evaluate and reclaim eligible P4/P3
                                      work and unnecessary caches.

  65--80%                             More aggressive background cleanup;
                                      suspend eligible P3 tasks.

  80--90%                             Prioritise memory recovery; stop
                                      eligible background processes and
                                      reduce optional activity.

  Above 90%                           Emergency reclamation; protect
                                      critical and active user work while
                                      terminating eligible disposable
                                      work.
  -----------------------------------------------------------------------

RAMAX must use hysteresis so that processes are not repeatedly started
and stopped around a threshold. For example, the system may enter a
pressure state at one threshold and leave it only after usage falls
below a lower threshold for a configured period.

### 8.3 What counts as RAM use?

The implementation must define the measurement precisely. It should
distinguish: - resident memory; - reclaimable file cache; - shared
memory; - reserved or pinned memory; - kernel memory; - process-private
memory; - and memory pressure or allocation failure.

The 50% trigger should be based on a documented system-wide metric.
RAMAX should not add shared memory multiple times or treat all cache as
unreclaimable application use.

### 8.4 Reclamation order

A default order: 1. discard safe, regenerable caches; 2. stop
speculative and disposable workers; 3. stop idle P4 processes; 4. stop
or suspend eligible P3 processes; 5. reduce optional background
activity; 6. apply stronger process policies if pressure remains high.

Critical services and active user tasks receive protection. Emergency
policy must still preserve filesystem and security integrity.

------------------------------------------------------------------------

## 9. Idle-task detection

A process is not idle merely because it is not the foreground window or
because its CPU usage is zero.

RAMAX should evaluate multiple signals:

1.  **User relevance:** Is the process supporting an active user task?
2.  **CPU activity:** Is it doing useful computation?
3.  **I/O activity:** Is it reading or writing data?
4.  **Network activity:** Is it transferring data for an active request?
5.  **Event wait state:** Is it waiting for an event that is still
    relevant?
6.  **Dependencies:** Does another active process require it?
7.  **Output activity:** Is it producing audio, video, notifications, or
    another requested output?
8.  **Task deadline:** Is it operating under an explicit execution
    window?
9.  **Resource cost:** How much memory and other resources does it
    retain?
10. **Reconstructability:** Can it be restarted or have its state
    restored?

### 9.1 Open application, idle background worker

This is one of RAMAX's defining behaviours.

An application may remain open while unnecessary background work
belonging to it is stopped.

Example: a browser can keep its visible window and active tab while
RAMAX terminates an independent idle preloader or helper process.

However, if the browser uses one process for both its visible interface
and a background operation, RAMAX cannot safely terminate only the
background operation without application support. It must preserve the
shared process or apply a safe process-wide action.

### 9.2 Active background work is not idle

Examples of work that may remain active even when its window is not
focused: - music playback; - a user-requested download; - an active file
copy; - a video export; - a backup currently inside its permitted
execution window; - a communication session the user has chosen to keep
active.

RAMAX may still apply a time limit or user policy to these tasks, but it
must not misclassify them as idle solely because the user is looking at
another window.

------------------------------------------------------------------------

## 10. Event-triggered execution windows

RAMAX supports designated event-triggered processes that receive a fixed
execution window after activation.

### 10.1 Fixed 15-minute rule

The user-defined rule is:

1.  An eligible event occurs.
2.  `eventman.le` dispatches the event.
3.  `taskmanager.le` activates the designated process.
4.  The 15-minute execution timer begins at activation.
5.  At the end of 15 minutes, the process is unloaded/terminated,
    whether its task completed or not.
6.  A later eligible event may activate it again under a new execution
    window.

**The 15-minute limit is measured from activation, not from the moment
the process becomes idle. There is no additional idle grace period.**

This is a hard execution-window policy for tasks assigned to it. RAMAX
must not silently extend the window because the task is nearly complete.

### 10.2 Example: cloud backup client

A cloud backup client such as OneDrive illustrates the intended policy:

-   The client is not required to remain resident throughout the desktop
    session.
-   A configured event, such as the user locking the screen, may request
    a backup run.
-   The client is started for that event.
-   It receives up to 15 minutes.
-   At the deadline, it is terminated even if the backup has completed
    or is still incomplete.
-   If the backup is incomplete, the next activation can continue only
    if the application or its storage protocol supports safe resumption.

RAMAX cannot guarantee that an unmodified third-party client will
checkpoint its work. It can enforce the deadline, but the application
may lose in-progress work. This is an explicit trade-off of the fixed
execution-window policy.

### 10.3 Deadline enforcement

-   The timer must use a monotonic clock so wall-clock changes do not
    extend or shorten the window.
-   The deadline must be associated with a specific process instance and
    activation.
-   A restarted process receives a new window only when a new eligible
    activation is authorised.
-   A process must not reset its own deadline.
-   Duplicate event delivery must not accidentally create unlimited
    concurrent instances.
-   At expiry, `taskmanager.le` requests termination and verifies that
    the process has exited.
-   If a process does not exit, the OS may use its supported
    forced-termination mechanism, subject to system safety rules.

### 10.4 Exceptions

Only explicitly classified critical system services should be exempt
from ordinary event-task deadlines. Any other exception must be visible
in policy and logs. A normal application must not be able to declare
itself critical.

------------------------------------------------------------------------

## 11. Lock-screen restricted mode

Lex OS has a distinct restricted operating profile when the user locks
the computer.

### 11.1 Intended behaviour

On lock: - most desktop UI features are disabled or unloaded; -
unnecessary desktop and application background processes are stopped; -
nonessential visual effects and widgets are disabled; - background
activity is heavily restricted; - essential security, authentication,
storage, power, and device functions remain available; - explicitly
permitted event-triggered work may run within its assigned execution
window.

The intended target is a **5% power/resource budget** compared with
normal desktop operation. This is a policy target that must be measured
and calibrated on real hardware. It is not a guarantee that every
machine will consume exactly 5% of its former wattage.

### 11.2 Lock-screen transition

1.  User locks the session.
2.  `eventman.le` emits the lock event.
3.  Power Manager enters the restricted profile.
4.  RAMAX reevaluates process classes and stops unnecessary desktop
    work.
5.  `taskmanager.le` applies process lifecycle actions.
6.  The lock-screen interface and essential services remain available.
7.  Permitted event-triggered tasks may start with their configured time
    limits.

### 11.3 Unlock transition

When the user unlocks: 1. authentication completes; 2. the desktop
session is restored; 3. essential display and input components become
available; 4. the desktop environment loads; 5. user-requested startup
and session applications are restored according to priority; 6. optional
background utilities remain demand-driven.

The desktop should not launch every optional service simultaneously.
Restoration should be staged to avoid a large CPU and RAM spike.

### 11.4 Lock is not sleep

Locking the session and entering system sleep are different events. A
locked computer may remain awake and perform permitted tasks. Sleep is a
platform power transition that may suspend most or all CPU execution.
RAMAX must coordinate with Power Manager rather than treating lock and
sleep as interchangeable.

------------------------------------------------------------------------

## 12. Process lifecycle

A typical RAMAX-managed process follows this lifecycle:

``` text
NOT RUNNING
    |
    | eligible startup, user action, or event
    v
START REQUESTED
    |
    v
STARTING
    |
    v
ACTIVE
    |
    +---- user task still needed ----------------> ACTIVE
    |
    +---- background work no longer needed ------> IDLE CANDIDATE
    |                                                   |
    |                                                   v
    |                                            POLICY EVALUATION
    |                                                   |
    |                                  +----------------+----------------+
    |                                  |                                 |
    |                                  v                                 v
    |                               KEEP                            SUSPEND / STOP
    |                                                                    |
    |                                                                    v
    |                                                            NOT RUNNING
    |
    +---- fixed execution deadline reached ----------------------> TERMINATE
    |
    +---- application exits --------------------------------------> EXITED
```

### 12.1 Possible actions

-   **Keep:** Process remains active because it is needed.
-   **Suspend:** Process is paused when safe and when retained memory is
    acceptable.
-   **Terminate:** Process exits and process-owned resources are
    released.
-   **Restart:** A later event or user action starts a new process
    instance.
-   **Checkpoint:** Supported state is saved before a planned stop.
-   **Defer:** RAMAX delays an action because a dependency, write, or
    safety condition requires it.

A fixed execution deadline is different from an ordinary idle decision.
When the hard deadline expires, the designated process is terminated
according to the deadline policy.

------------------------------------------------------------------------

## 13. State preservation and recovery

RAMAX should preserve state when the OS or application provides a safe
mechanism. It must not imply that arbitrary application memory can be
serialized and restored safely.

### 13.1 State categories

  -----------------------------------------------------------------------
  State type                          Recovery expectation
  ----------------------------------- -----------------------------------
  OS-managed application session      May be restored by the
  metadata                            desktop/session manager.

  Application-supported checkpoint    May be restored if the application
                                      supports it.

  Files already saved to storage      Remain available.

  Unsaved document changes            Recoverable only if the application
                                      or OS has a valid recovery
                                      mechanism.

  In-progress network transfer        Resumable only if the
                                      application/protocol supports it.

  Volatile process memory             Lost on termination unless
                                      explicitly checkpointed by a
                                      supported mechanism.
  -----------------------------------------------------------------------

### 13.2 Checkpoint policy

Before a planned termination, RAMAX may request a checkpoint when
supported and when the policy permits time for it. Checkpointing must
not silently extend a hard 15-minute execution window.

For hard-deadline tasks, any checkpoint must occur within the allotted
window. At expiry, termination proceeds.

### 13.3 Data safety

RAMAX must not terminate the storage manager or bypass filesystem
consistency mechanisms. It should rely on OS-managed write ordering,
filesystem journaling or equivalent consistency mechanisms, and
documented flush operations.

A process being terminated does not mean its external server, upload
target, or remote filesystem has acknowledged all data.

------------------------------------------------------------------------

## 14. Application compatibility without developer cooperation

RAMAX is designed to work at the OS boundary.

### 14.1 What works without application changes

For an ordinary application, the OS can generally: - observe process
identity and resource use; - determine whether a process is foreground
or background; - start the application; - suspend or terminate a process
using supported OS facilities; - observe exit status; - and release
resources owned by an exited process.

This is sufficient for process-level management.

### 14.2 What cannot be guaranteed without application support

RAMAX cannot reliably: - identify every internal application task; -
safely terminate one arbitrary thread while preserving the rest of its
process; - know whether an application has unsaved in-memory state; -
checkpoint arbitrary process memory and restore it portably; - guarantee
an interrupted upload or download can resume; - or infer all
application-specific dependencies from CPU and memory statistics alone.

### 14.3 Compatibility strategy

RAMAX should use three levels of control:

1.  **OS-observable control:** Apply process-level policy using OS
    metadata and lifecycle primitives.
2.  **Trusted service metadata:** Use signed or trusted manifests for
    system services and packaged applications.
3.  **Optional application integration:** Use application-provided
    lifecycle/checkpoint interfaces when available, without requiring
    them for baseline operation.

An application must not gain elevated priority merely by claiming it is
essential.

------------------------------------------------------------------------

## 15. Process Registry and metadata

RAMAX needs a registry of process information. The registry may be
maintained by RAMAX or queried from kernel/task-manager facilities.

A conceptual process record:

``` text
ProcessRecord {
    process_id
    process_generation
    executable_identity
    parent_process_id
    package_identity
    process_class
    policy_source
    startup_category
    lifecycle_state
    foreground_status
    user_task_status
    cpu_activity
    memory_usage
    io_activity
    network_activity
    active_handles
    dependency_ids
    checkpoint_capability
    activation_event
    activation_timestamp
    execution_deadline
    lock_screen_policy
    termination_reason
}
```

The `process_generation` field prevents stale process identifiers from
accidentally applying policy to a different process that later reuses
the same ID.

The registry must not store secrets or application data unnecessarily.
Access should be restricted and auditable.

------------------------------------------------------------------------

## 16. Policy configuration

RAMAX should have centrally managed defaults with user-visible controls
for noncritical policies.

Conceptual configuration:

``` toml
[ramax]
enabled = true
memory_reclaim_trigger_percent = 50
use_hysteresis = true

[ramax.memory_bands]
normal_max = 50
moderate_max = 65
high_max = 80
critical_max = 90

[ramax.event_execution]
default_window_minutes = 15
deadline_clock = "monotonic"
terminate_at_deadline = true
allow_implicit_extension = false

[ramax.lock_screen]
restricted_mode = true
power_budget_target_percent = 5
disable_nonessential_ui = true
allow_approved_event_tasks = true

[ramax.startup]
stagger_user_startup = true
prefer_event_triggered_services = true

[ramax.idle]
evaluate_multiple_activity_signals = true
protect_active_user_tasks = true
respect_process_dependencies = true
```

This is illustrative configuration, not a final parser or implementation
contract. The exact syntax, supported values, and security model must be
defined during implementation.

Users should be able to inspect why a process was kept, suspended, or
terminated. Essential security and system policies must not be weakened
by ordinary application configuration.

------------------------------------------------------------------------

## 17. Security and reliability

RAMAX has authority over process lifecycle and therefore must be treated
as a security-sensitive system component.

Requirements: - only trusted system components may assign P0/P1
classifications; - applications cannot elevate their own criticality; -
process identity must be verified before lifecycle actions; - stale
process IDs must not target a different process instance; - policy files
must have controlled ownership and permissions; - event messages must be
authenticated or validated; - application manifests must be trusted
before being used for privileged decisions; - all termination decisions
must include a reason code; - RAMAX must not expose a general
privilege-escalation interface; - failure of RAMAX must not disable
kernel memory safety or process isolation.

### 17.1 Failure behaviour

If RAMAX crashes or becomes unresponsive: - the kernel continues normal
scheduling and memory safety; - critical services remain protected by
independent OS policy; - `taskmanager.le` must not terminate arbitrary
processes merely because RAMAX is unavailable; - the system should enter
a conservative fallback policy; - RAMAX should be restarted by the
service supervisor where safe; - and the failure should be recorded.

### 17.2 Avoiding process restart loops

RAMAX must prevent repeated start/stop cycles caused by a service
repeatedly triggering itself. Use per-process backoff, duplicate-event
suppression, and policy-visible restart limits where appropriate.

------------------------------------------------------------------------

## 18. Logging and observability

RAMAX logs should be concise and useful. Avoid noisy per-second activity
and routine messages that do not help diagnose a decision.

Record: - memory-pressure state changes; - process start, suspend,
resume, and termination decisions; - fixed execution-window start and
expiry; - lock-screen and unlock transitions; - dependency-based
protection decisions; - failed lifecycle actions; - policy overrides; -
RAMAX faults.

Each decision should include: - timestamp; - process identity and
generation; - action; - reason; - relevant policy; - memory-pressure
state; - event or deadline identifier; - and result.

Example:

``` text
[RAMAX][WARN] memory pressure entered: 50%
[RAMAX][INFO] terminated process=thumbnail-worker reason=disposable
[RAMAX][INFO] event task started: cloud-backup deadline=15m
[RAMAX][WARN] event task deadline reached: cloud-backup action=terminate
[RAMAX][INFO] lock-screen profile enabled budget_target=5%
```

Production logs should support severity filtering. Routine process
polling should not flood logs.

------------------------------------------------------------------------

## 19. User experience

RAMAX should mostly operate automatically. Users should not need to
manage individual workers manually.

The desktop should provide a RAMAX status view showing: - current memory
use and pressure state; - active, suspended, and terminated background
processes; - recent RAMAX decisions; - startup classification; -
event-triggered task policies; - lock-screen restricted-mode status; -
and applications that could not be safely managed.

A user should be able to inspect a decision such as:

> "Background preloader stopped: no active consumer; process was
> classified as disposable."

For an event task:

> "Cloud backup started after lock-screen event. Execution window: 15
> minutes. Process terminated at deadline."

RAMAX must not imply that a backup completed if it merely reached its
deadline.

------------------------------------------------------------------------

## 20. Example scenarios

### 20.1 Desktop startup

1.  Kernel and essential services start.
2.  `eventman.le`, `taskmanager.le`, and RAMAX become available.
3.  The desktop becomes ready.
4.  User-requested startup applications launch in a staged sequence.
5.  Event-triggered applications remain unloaded until needed.
6.  RAMAX begins monitoring memory and process activity.

### 20.2 Browser remains open

1.  User opens a browser.
2.  Browser window and active work remain available.
3.  An independent speculative preloader becomes unnecessary.
4.  RAMAX confirms that no active consumer or dependency needs it.
5.  RAMAX asks `taskmanager.le` to terminate the preloader.
6.  Browser window remains open.

If the preloader is not a separate process and cannot be safely
controlled independently, RAMAX must not kill an arbitrary browser
thread.

### 20.3 RAM use passes 50%

1.  Memory Manager reports the configured memory metric above 50%.
2.  RAMAX enters memory reclamation evaluation.
3.  It checks caches, P4 processes, P3 processes, and dependencies.
4.  Safe caches and disposable workers are reclaimed first.
5.  RAMAX records actions and checks whether pressure has eased.
6.  It escalates only if memory pressure remains high.

### 20.4 OneDrive-style event task

1.  User locks the desktop.
2.  `eventman.le` dispatches the configured lock event.
3.  RAMAX authorises the backup task.
4.  `taskmanager.le` starts the process and records the activation time.
5.  The process receives a 15-minute execution window.
6.  If it finishes early, it may exit normally.
7.  If it remains running at 15 minutes, it is terminated.
8.  An incomplete backup may resume on a later activation only if the
    application supports it.

### 20.5 Unlock

1.  User unlocks the computer.
2.  Authentication and session restoration complete.
3.  Desktop-critical services start first.
4.  The desktop becomes interactive.
5.  User startup applications are restored in priority order.
6.  Optional services remain unloaded until requested.

### 20.6 Sleep

1.  Power Manager announces a sleep transition.
2.  RAMAX stops or prepares eligible user-space tasks according to sleep
    policy.
3.  Supported checkpoint operations occur within permitted time.
4.  Power Manager and platform facilities perform the sleep transition.
5.  On wake, event and session restoration policies run.

Lock-screen mode must not be confused with sleep mode.

------------------------------------------------------------------------

## 21. Implementation phases

### Phase 0 --- Platform capability audit

Before implementation: - identify the existing kernel/process APIs; -
identify available memory statistics; - determine process suspend and
terminate capabilities; - map service dependencies; - identify how
startup applications are represented; - determine lock/unlock and
sleep/wake event sources; - identify filesystem and checkpoint
capabilities.

Do not assume that a required primitive exists. Document gaps and use
supported facilities.

### Phase 1 --- Process Registry and visibility

Implement: - process enumeration; - stable process-instance identity; -
process classification; - memory and activity metrics; - concise
decision logging; - read-only status reporting.

No automatic aggressive termination should be enabled until the registry
is reliable.

### Phase 2 --- Safe lifecycle control

Implement: - start and terminate requests; - process-exit
verification; - dependency protection; - duplicate-start prevention; -
safe fallback behaviour; - manual/test policy mode.

### Phase 3 --- RAM pressure management

Implement: - 50% initial trigger; - configurable response bands; -
reclaimable-cache handling; - P4/P3 reclamation; - hysteresis; -
pressure escalation and recovery tests.

### Phase 4 --- Idle background task control

Implement: - multi-signal idle evaluation; - foreground and user-task
protection; - dependency-aware worker management; -
application-open/background-worker test cases; - process-level fallback
when task-level control is unavailable.

### Phase 5 --- Startup management

Implement: - essential, user-requested, and event-triggered
categories; - staged user startup; - demand-start services; -
user-visible startup policy.

### Phase 6 --- Event execution windows

Implement: - event-to-task mapping; - monotonic 15-minute deadlines; -
exact activation-time accounting; - deadline termination; -
duplicate-event suppression; - incomplete-task reporting.

### Phase 7 --- Lock-screen restricted mode

Implement: - lock/unlock event handling; - nonessential UI shutdown; -
restricted background policy; - 5% power/resource target measurement; -
staged desktop restoration.

### Phase 8 --- Recovery and compatibility

Implement: - supported checkpoints; - application/session restoration; -
failure handling; - third-party application compatibility tests; -
power-state and storage-integrity tests.

------------------------------------------------------------------------

## 22. Testing and acceptance criteria

RAMAX must be tested on real workloads as well as controlled test
processes.

### 22.1 Core functional tests

-   [ ] RAMAX enumerates running processes correctly.
-   [ ] Process identity remains correct when IDs are reused.
-   [ ] P0 services are protected.
-   [ ] P1 services are protected while required.
-   [ ] P3/P4 processes can be reclaimed when eligible.
-   [ ] Active user work is not classified as idle merely because it is
    unfocused.
-   [ ] An open application can remain running while an independent idle
    worker is terminated.
-   [ ] RAMAX does not terminate arbitrary threads inside a shared
    process.
-   [ ] Dependencies prevent unsafe service termination.
-   [ ] RAM use above 50% triggers evaluation.
-   [ ] Hysteresis prevents rapid threshold oscillation.
-   [ ] Startup categories behave as configured.
-   [ ] Event-triggered tasks receive a 15-minute window from
    activation.
-   [ ] The deadline is enforced even if the task is incomplete.
-   [ ] Restarting a process does not silently extend the previous
    activation.
-   [ ] Lock-screen mode disables nonessential UI and background
    activity.
-   [ ] Unlock restores the desktop in stages.
-   [ ] Sleep and lock are handled as distinct states.
-   [ ] RAMAX failure activates conservative fallback behaviour.

### 22.2 Data-safety tests

-   [ ] Terminating an event task does not corrupt the filesystem.
-   [ ] Supported checkpoints can be restored.
-   [ ] Unsupported application state is not falsely reported as saved.
-   [ ] Incomplete backups are reported as incomplete.
-   [ ] Network tasks are not falsely reported as successful after
    forced termination.
-   [ ] A process with active storage dependencies is handled safely.

### 22.3 Performance tests

Measure: - RAMAX's own resident memory; - CPU overhead during normal
desktop use; - process enumeration overhead; - decision latency; -
memory reclaimed by each action; - time to desktop readiness; -
lock-screen power consumption; - unlock restoration time; - and process
restart overhead.

The 5% lock-screen target must be evaluated using actual power
measurements against a documented baseline. It must not be declared
achieved merely because fewer processes are running.

### 22.4 Acceptance principles

RAMAX is successful when it: 1. reduces unnecessary background resource
use; 2. preserves active user work; 3. obeys configured hard execution
windows; 4. handles process dependencies safely; 5. works with ordinary
applications at the process boundary; 6. provides explainable decisions;
7. and remains lightweight itself.

------------------------------------------------------------------------

## 23. Open engineering decisions

These points require implementation research and testing. They are not
permission to weaken the established product rules.

1.  **Memory metric:** Which exact system-wide memory statistic drives
    the 50% trigger?
2.  **Hysteresis:** What recovery threshold and minimum dwell time
    prevent oscillation?
3.  **Idle thresholds:** How long must a task show no relevant activity
    before it becomes eligible?
4.  **Process metadata:** Which classifications come from trusted OS
    manifests, package metadata, or runtime observation?
5.  **Task-level integration:** Which applications can expose safe
    worker controls, and what is the process-level fallback?
6.  **Power target:** What is the exact measurement baseline for the 5%
    lock-screen target?
7.  **Deadline termination:** Which kernel/task-manager mechanism
    provides reliable termination at 15 minutes?
8.  **Checkpoint support:** Which applications and OS components support
    checkpoints without extending a hard deadline?
9.  **Startup policy UX:** Where do users inspect and configure startup
    categories?
10. **Fallback mode:** What conservative policy applies if RAMAX or
    `taskmanager.le` fails?

------------------------------------------------------------------------

## 24. Lex OS architectural fit

Lex OS follows a hybrid **Binary + Ternary** direction: - binary
interfaces at hardware, CPU, driver, and syscall boundaries; - ternary
representations or algorithms may be used internally where they provide
a concrete advantage; - the architecture remains hybrid rather than
forcing every subsystem into one representation.

RAMAX should follow the same principle. Its process-control interfaces
must use the existing OS and kernel's supported binary interfaces.
Internal policy evaluation may use whichever representation is practical
and beneficial. Ternary logic is not a requirement for the first
implementation.

RAMAX is a user-space/system-service architecture layered over the
existing Lex OS foundation. It does not require inventing a new kernel
before the feature can be designed.

------------------------------------------------------------------------

## 25. Final product definition

**RAMAX (RAM + MAX)** is Lex OS's adaptive resource-management
subsystem.

It: - monitors system memory and process activity; - begins reclamation
evaluation when RAM usage exceeds 50%; - distinguishes essential
services, active applications, background work, and disposable
processes; - removes unnecessary background tasks even while their
parent application remains open, when safe process boundaries allow
it; - stages startup applications instead of launching everything at
boot; - enforces fixed 15-minute execution windows for designated
event-triggered tasks; - enters a restricted lock-screen profile with a
5% power/resource budget target; - coordinates with `eventman.le`,
`taskmanager.le`, the Memory Manager, and Power Manager; - and restores
applications and services when they are needed again.

### RAMAX's rule

> **If work is not needed, it should not keep consuming resources. If
> work is needed, RAMAX should make those resources available.**

**RAMAX --- RAM + MAX. Maximum useful work. Minimum unnecessary resource
use.**
