# Typed Execution Plan

**Status**: Authoritative source
**Referenced by**: [configuration_doctrine.md](configuration_doctrine.md), [bounded_inference_memory.md](bounded_inference_memory.md), [managed_state_transitions.md](managed_state_transitions.md), [runtime_modes.md](runtime_modes.md), [../development/assistant_workflow.md](../development/assistant_workflow.md), [../../DEVELOPMENT_PLAN/README.md](../../DEVELOPMENT_PLAN/README.md), [Memory Admission and Engine Execution](../../DEVELOPMENT_PLAN/phase-7-memory-admission-and-engine-execution.md)

> **Purpose**: Define the generated-Dhall execution language and runtime-evidence refinement that
> make an unbounded command, unenforced inference, or unroutable model structurally unrepresentable.

## TL;DR

- Generated Dhall describes a closed execution plan, not a bag of descriptive settings. The wire
  uses proper Dhall unions and `Natural` quantities and carries no transitional descriptive shape.
- The Haskell capability core carries one requirement and one enforcement mechanism per physical
  resource a placement consumes, as resource-indexed ADTs. The strength of that mechanism — a ceiling
  installed before the engine's first allocation, or sampling alone — is part of the type rather than
  a remark beside it; text tags plus zeroed inapplicable fields are forbidden in the generated
  language.
- Decoding proves structural validity. Runtime probes refine the decoded plan into opaque
  capabilities proving that the declared mechanism exists now, on this machine, at the strength the
  plan claims for it.
- Coordinator routing and topic permissions come from the compiled graph. Engine refinement
  determines which placements are executable. Process launch requires an `ExecutableModel`.
- Coordinator and engine handling is total: unavailable, empty-model, unknown-model, wrong-route,
  and malformed requests become terminal failed results before source removal or acknowledgement.
- There is no supported constructor for an unenforced execution plan and no launch function that
  accepts raw decoded configuration.

## The Rule

The supported execution path has four boundaries:

```text
binary-generated Dhall
  -> decoded plan
  -> validated and runtime-refined plan
  -> capability-gated execution
```

| Boundary | Input | Output | Invalid states rejected |
|---|---|---|---|
| Dhall typecheck | generated expression | structurally typed expression | missing union payloads, fields from the wrong alternative, negative quantities |
| Haskell decode and compile | `RawRuntimeConfig` | `CompiledRuntimePlan` | zero quantities, dangling pool/member references, incompatible budget shape, unroutable models |
| Engine admission and refinement | `CompiledRuntimePlan` + requirement and enforcement observations | `RuntimePlan` with executable and unavailable maps | no admissible model in a nonempty graph, an unavailable sampler for any resource the placement consumes, ineffective outer cgroup envelope, unavailable Apple footprint probe, unavailable NVIDIA accounting, chart/config limit drift, a lane that declares an installed ceiling its mechanism cannot install |
| Capability-gated routing/execution | coordinator projections from `CompiledRuntimePlan`; engine projections from `RuntimePlan` | total outcomes | raw unbounded command spawn, coordinator routing without compiled placement/daemon authority, engine launch without a matching grant and enforcer |

Configuration constrains the permitted mechanism. Engine refinement checks the live envelope and
samplers. For a lane with an installable limit, the capped launch path applies it to the child.
These operations have different evidence and failure modes.

## Closed Dhall Language

The reflected schema uses proper alternatives: every enum-like choice in the substrate wire is a
Dhall union rather than `Text` refined after decode, and every quantity is `Natural` rather than
`Integer`. The union-typed fields are `runtimeMode`, engine-pool `subscription`, and request-shape `fieldType`.
The role union moved with the contract split: a daemon role is a fact about one box, so it is spelled
on the machine contract (`machine.role`) rather than on the system contract every box shares.

`adapterType` and `source` use domain types (`EngineAdapterType`, `PodMemoryLimitSource`) rather than
raw `Text` refined by membership or non-blank checks. An unsupported adapter type and a blank
enforcer source are therefore not constructible terms.

`configEdgePort` is not part of the execution language. The routed port is
`ClusterState.edgePort`, chosen during `cluster up`; it does not travel through this wire format.

Two mechanical facts are load-bearing. A Dhall union alternative is a **label**, so the wire spelling
is `AppleSilicon`, not `"apple-silicon"`; invalid legacy spellings receive a targeted diagnostic
instead of a bare structural type error, and so does every field the language has since retired —
including `daemonRole`, whose invalid aliases (`frontend`, `cluster`, `host`) are values a union
cannot express at all.
`genericAutoWith` dispatches on a datatype's GHC-Generics shape, so a
**single-constructor** mirror derives as a record rather than as a one-alternative union;
`fieldType` needs an explicitly built union decoder, which the generate-then-decode round trip is
what catches.

Haskell expresses requirements and enforcement mechanisms as resource-indexed ADTs.
The following schematic describes their semantics. Use the reflected schema for the exact
wire fields. Derived requirements, effective arena sizes and grants belong to engine execution.

```dhall
let HostPartition =
      { physicalMib : Natural
      , vmReserveMib : Natural
      , headroomMib : Natural
      }

let SamplingPolicy = { pollingIntervalMicros : Natural }

let HostEnvelope =
      < UnifiedHostPartition : HostPartition
      | OuterPodEnvelope : { outerCgroupHeadroomMib : Natural }
      >

let HostMechanism =
      < InstalledDataSegmentCeiling : { backstop : SamplingPolicy }
      | SampledFootprintOnly : { backstop : SamplingPolicy }
      >

let MemoryEnforcement =
      { host : { envelope : HostEnvelope, mechanism : HostMechanism }
      , device :
          Optional
            { deviceIds : List Natural
            , arenaMib : Natural
            , backstop : SamplingPolicy
            }
      }
```

The union names **what a lane installs**, not which loop it runs. One sampling kernel serves every
resource, so three per-platform watchdog alternatives would spell an implementation detail three
times and still leave the load-bearing distinction unsaid: `InstalledDataSegmentCeiling` claims a
kernel limit in force before the engine's first allocation, with the backstop covering the residue
that limit does not charge, while `SampledFootprintOnly` claims detection and nothing more. A lane
  that can install no ceiling has only the second spelling available, so an unsupported claim of
  prevention is a refusal at refinement rather than a sentence in a comment. The closed lane table
  declares mechanism; cohort calibration is its validation receipt, not a runtime constructor.

The device arm has no mechanism alternative to choose from, because no kernel mechanism bounds
device memory on any supported lane: it names the devices, the arena the admitted quantity sizes,
and the backstop's cadence. Giving it a `< Prevented | Sampled >` union would offer a strength no
platform can supply.

The exact expression remains owned by the Haskell decoder types and is emitted by `infernix
internal dhall-schema substrate`; this document owns its semantics. The schema must not encode
alternatives as `kind : Text`, arbitrary `resource : Text`, or one record containing fields for
every alternative. `Natural` removes negative values; Haskell smart constructors reject zero and
enforce relationships Dhall cannot express.

The following schematic combines placement and runtime facts. The configured model supplies
the execution shape. The engine derives `ModelResourceRequirement` from the observed artifact
and loader shape, then admits the corresponding resources. The generated descriptor contains
no `requirement` field.

```dhall
let LoadStrategy =
      < ResidentInHost
      | StreamedToDevice : { stagingWindowMib : Natural }
      >

let ExecutionShape =
      { contextLengthTokens : Natural
      , batchSize : Natural
      , maxGenerationTokens : Natural
      , loadStrategy : LoadStrategy
      }

{ model : ModelDescriptor
, pool : Text
, shape : ExecutionShape
, requirement :
    { hostResidentMib : Natural
    , deviceResidentMib : Optional Natural
    }
, enforcement : MemoryEnforcement
}
```

Neither field of `requirement` is a copy of the other. Host residency and device residency are
different formulas with different drivers, and `StreamedToDevice` is why: under it the host term is
the staging window rather than the model, so a single `residentMemoryMib` admitted against both
resources would be wrong twice — oversized against the host and unrelated to the device. Both
quantities are derived from the artifact and the execution shape rather than authored, under the
derivation and its refusals owned by
[bounded_inference_memory.md](bounded_inference_memory.md).

Admission requires complete checkpoint accounting on both the staged and local-cache paths.
The current selectors refuse multiple recognized checkpoint candidates. Neither a file inventory
nor a readable header proves an aggregate requirement for a sharded model. The physical-resource
account must also cover retained state and reconstruction buffers.

## Compile And Refinement Boundary

Raw decoded records stay inside the configuration boundary. Coordinator routing uses the
compiled graph. The executing member refines that graph before it can launch work.

```haskell
compileRuntimePlan
  :: RawRuntimeConfig
  -> Either ConfigErrors CompiledRuntimePlan

refineRuntimePlan
  :: RuntimeObservation
  -> CompiledRuntimePlan
  -> Either RefinementErrors RuntimePlan
```

Compilation checks the following graph properties.

- Each model has one legal execution placement for the active runtime mode.
- Each referenced pool and member exists and has a compatible location and resource class.
- Each daemon has the exact role, member, location, derived topics, result topic, subscription
  and connection mode required by that graph, producing an opaque `CompiledDaemon`.
- CPU work cannot select a VRAM enforcer and GPU-required work cannot select a RAM-only enforcer.
- Each compiled route is authorized by its `CompiledDaemon`.
- Topic families for coordinator requests, results, bootstrap requests, bootstrap readiness and
  engine routes have disjoint names.

A `CompiledPlacement` carries the model descriptor, engine binding and routes. The coordinator
uses these placements and `CompiledDaemon` capabilities to route requests. Admission requires the
executing machine's own requirement and enforcement observations. `refineRuntimePlan` compares the
derived requirements to its budget, creates resource-indexed grants for fitting models and checks
the matching live enforcers before constructing an `ExecutableModel`.

**Refinement is engine-only.** The webapp uses its presentation view. The coordinator can
publish readiness from the compiled plan. Each engine checks its own sampler, live Linux
`memory.max` or Apple host partition, and device capacity where applicable before readiness.
The coordinator's pod may have a different memory envelope.

The engine startup wrapper `refineCompiledRuntimePlan` gathers observations, calls the pure
`refineRuntimePlan` and wraps a successful `RuntimePlan` with single-flight authority and
pending-stage reconciliation in an opaque `EngineExecutionPlan`. `publishedResultFromRequest`
requires this capability on the WebSocket and filesystem-spool paths. The coordinator and
webapp have no authority to launch inference subprocesses.

On successful refinement, each compiled model occurs in one of two disjoint `RuntimePlan`
maps keyed by model ID. `runtimeExecutables` supplies launch authority. `runtimeUnavailable`
supplies the typed engine-side refusal for a routed request, including `ModelMemoryLimitExceeded`
or `ModelRequirementUnderivable`. Healthy models can continue serving. A nonempty graph with
no admitted model fails refinement with `NoAdmissiblePlacement`. Missing or incompatible
enforcement evidence for an admitted placement also fails refinement.

Request consumption is likewise total on both coordinator and engine paths. An empty model id,
unknown model, or route/capability mismatch produces a failed `InferenceResult`; malformed protobuf
produces a typed malformed failed result. On the file-spool harness path, the terminal result is
written before the source file is removed. On Pulsar, the terminal result is published before the
source message is acknowledged. No invalid request is silently dropped, indefinitely redelivered,
or allowed to reach an engine through a fallback route.

There is no raw topic publisher. Model-bootstrap publication accepts only an opaque
`ModelBootstrapRequestCapability` prepared from the compiled plan. The consumer revalidates the
exact model identity, compiled download URL, and canonical UTC request timestamp before download,
upload, or ready-event side effects. `TopicFamilyCollision` rejects any cross-family reuse among
coordinator request, result, bootstrap request, bootstrap ready, and derived engine-route topics.
Generated substrate Dhall is converted to bytes with explicit UTF-8 encoding.

## Resource-Indexed Execution

Admission capacity and execution enforcement are distinct. Admission capacity answers whether work
may start; the execution ceiling is the exact quantity the launched process is held to — and *how*
it is held there differs by resource, which is the reason the two are not one number. On a host lane
whose ceiling is installed by the launch prefix before the engine's first allocation,
the process is literally prevented from exceeding it: the over-budget allocation is refused inside
the process, and nothing observes a breach because none occurs. On the device, and on any lane that can only sample,
nothing prevents the allocation at all: the ceiling is the quantity a sampled footprint is compared
against, and a measured breach terminates the group and names the resource it breached together with
the footprint it observed. A contract that requires prevention refuses readiness on a lane offering
only detection, rather than accepting the weaker mechanism under the stronger word.

```haskell
executeExecutableInferenceWithKVCache
  :: Text
  -> Paths
  -> IO (Maybe EngineCpuTimingContext)
  -> Maybe KVCache.EngineKVCache
  -> Maybe KVCache.KVCacheRequestSeed
  -> Maybe Prefix.VerifiedConversationPrefix
  -> ExecutableModel
  -> InferenceRequest
  -> IO (Either ErrorResponse InferenceResult)
```

An Apple unified-memory grant cannot be consumed by a Linux cgroup enforcer; a VRAM grant cannot be
consumed by a RAM enforcer. Constructors for `Enforcer resource`, `MemoryGrant resource`, and
`ExecutableModel` remain hidden. The package-internal worker derives the only legal process command
from the engine binding carried by that same executable value; arbitrary shell or cluster-config
command overrides are absent. The execution shape the cache term was derived from travels inside
that same executable value onto the typed worker request, so the engine runs the context length,
batch, generation bound and load strategy used in engine-side admission.

The optional cache handle identifies a backend capability, not proof of a hash-map lookup.
Conversation input is reconstructed from its tenant-scoped durable prefix; reuse requires
successfully constructed engine state with matching model, tokenizer/template, shape, context,
and prefix identity. Unsupported backend reuse takes an explicit bounded replay path. Failed
construction publishes no valid reusable state, and retained state remains charged to the budget.

The declared load strategy matches the invocation that actually runs. In particular, the CUDA GGUF
row invokes the CPU-only llama.cpp payload with `--gpu-layers 0`, so it declares
`LoadResidentHost`: its host formula includes the model bytes and its placement carries no NVIDIA
VRAM grant or device sampler.

Engine refinement creates the grant from the artifact-derived requirement. The execution bound is a
separate value with explicit provenance: an engine-owned projection widens it where upstream ships
a trustworthy projection tool, while a family with no such tool is bounded by the already-admitted
per-execution lane budget. That distinction is required even for a native runner. A legacy Whisper
GGML object's extent establishes its conservative resident weight charge, but it does not describe
whisper.cpp's compute buffers, allocator arenas, or input-decoder working set; treating native code
as intrinsically negligible would turn a correct admission into an allocation failure under the
installed ceiling.

Enforcement is one ceiling installer plus one resource-parameterised sampling kernel, not one
implementation per platform. The installer is what differs between lanes; the kernel differs only in
which resource it reads:

- **the installer** — on the Linux lanes the engine starts behind a fixed public-tool launch prefix
  that lowers the soft and hard data-segment limit and then replaces itself with the engine image, so
  the ceiling binds before the first allocation and cannot be raised back by the process it binds. It
  is a closed constructor: its only free values are quantities rendered from indexed types, and the
  executable and argument vector come from the already-closed engine command, so neither a caller nor
  a manifest can supply an enforcement executable. `apple-silicon` installs nothing, because Darwin
  reports the address-space limit as infinite and rejects every finite ceiling written against it;
- **the backstop** — one sampling loop parameterised by the resource it observes: process-group
  physical footprint on `apple-silicon` through fixed, absolute `/usr/bin/top` and
  `/usr/bin/footprint` commands under one total deadline and bounded captures, process-group
  anonymous residency on the Linux lanes through `/proc`, and per-process device bytes through a
  fixed device query. No caller-supplied observer command and no direct FFI exist on any of the
  three. The polling interval belongs to this loop and to nothing else, because a prevented breach
  has no cadence — the kernel refuses the allocation at the instant it is made. Terminal procfs tasks
  are excluded from the live group; a no-live-member sample receives four fresh observations at that
  interval, reappearance resumes enforcement, and persistent absence completes normally only when the
  leader is terminal or absent. Stable-live or unreadable evidence remains typed fail-closed, and the
  loop never waits on the engine `ProcessHandle`, leaving one owner for reap;
- **conformance** — the engine reads its own installed limit back after the image is replaced and
  before it loads a weight, and reports it on the worker channel. A limit that was written and a
  limit the running image is bound by are two claims, and only the process that will allocate can
  make the second.

The pod cgroup on `linux-cpu` is a larger verified outer envelope covering the daemon, the admitted
child ceiling, and inter-sample overshoot; it is never the per-request breach classifier. On
`linux-gpu` engine refinement admits device-using models against the two independently indexed
limits of `DualEnforcedBudget`. It requires a live NVIDIA sampler and sufficient device capacity.
The capped-engine kernel runs one backstop per grant. A pod
limit or a CUDA exit code is never accepted as device evidence: an unavailable sampler is
`NvidiaSamplerUnavailable` at refinement and `EngineEnforcementUnavailable` at run time. A
`linux-gpu` model that does *not* use the device stays on the host lane alone, because a device grant
it would never consume is not evidence of anything.

What each lane may declare is fixed by what it can install: `apple-silicon` declares detection,
`linux-cpu` and `linux-gpu` declare prevention over private writable mappings and detection over the residue, and the device half
declares admission plus arena sizing plus detection everywhere. The per-lane table is owned by
[bounded_inference_memory.md](bounded_inference_memory.md).

If a mechanism cannot be verified at the strength the plan declares, refinement fails and the engine
member never becomes ready. A pod-wide capacity value or CUDA OOM classification is not evidence that
an individual model ceiling is enforced.

## Bounded Command Language

Cluster and provisioning operations use closed command constructors paired with generated policies:

```dhall
let RetryPolicy =
      < Never
      | Bounded : { attempts : Natural, backoffMicros : Natural }
      >

let CommandPolicy =
      { timeoutMicros : Natural
      , retry : RetryPolicy
      , failureClass : < Fatal | TransientThenFatal | IdempotentAbsence >
      }

let CommandPolicies =
      { kindRead : CommandPolicy
      , kindCreate : CommandPolicy
      , kindDelete : CommandPolicy
      , nvkindCreate : CommandPolicy
      , kubectlRead : CommandPolicy
      , kubectlApply : CommandPolicy
      , kubectlDelete : CommandPolicy
      , kubectlWait : CommandPolicy
      , kubectlExec : CommandPolicy
      , helmUpgrade : CommandPolicy
      , helmDependency : CommandPolicy
      , helmRepository : CommandPolicy
      , helmRender : CommandPolicy
      , dockerExec : CommandPolicy
      , dockerProbe : CommandPolicy
      , dockerBuild : CommandPolicy
      , dockerInspect : CommandPolicy
      , dockerPull : CommandPolicy
      , dockerTag : CommandPolicy
      , dockerCopy : CommandPolicy
      , dockerStreamImport : CommandPolicy
      , dockerNetwork : CommandPolicy
      , containerRuntimePull : CommandPolicy
      , hostProbe : CommandPolicy
      , hostMutation : CommandPolicy
      , curlProbe : CommandPolicy
      , archiveRead : CommandPolicy
      , gpuUserspaceSync : CommandPolicy
      , imagePublicationLogin : CommandPolicy
      , imagePublicationInspect : CommandPolicy
      , imagePublicationPull : CommandPolicy
      , imagePublicationVerify : CommandPolicy
      , imagePublicationTag : CommandPolicy
      , imagePublicationPush : CommandPolicy
      , imagePublicationRemove : CommandPolicy
      , imagePublicationCopy : CommandPolicy
      }
```

The generated record has exactly these 36 production fields. Test-only kernel probes are not
operator-configurable. `Natural` excludes negative values; `compileCommandPolicyPlan` rejects zero
or machine-overflowing timeouts and rejects zero or overflowing `Bounded` attempts/backoffs. Its
opaque record shape gives `commandPolicyFor` an exhaustive field for every `ClusterOperation`
instead of a partial text-keyed lookup.

The library-internal `Infernix.Cluster.Command` module defines abstract `ClusterCommand` values
through semantic builders. The renderer owns executable selection, CLI verbs and option order,
fixed scripts/manifests, stdin, redacted labels, repository-working-directory intent, and the typed
scratch `KUBECONFIG` required by Kind create/delete and nvkind create. It also records the exact
required `HostTool` set. The command module and `Infernix.Cluster.Subprocess` are not exposed, so
external callers cannot compose their builders, compiler, and runner around lifecycle evidence.
The two fixed Bash pipelines explicitly require both Bash and Docker; selecting an unrelated
command does not require unsupported tools. Bash is a domain dependency of those pipelines, not a
universal subprocess-kernel dependency.

Raw operator kubectl tokens do not reopen `ClusterCommand`. They inhabit the separate
`OperatorKubectlCommand` type, whose smart constructor rejects an empty command and target-changing
target, identity, credential, impersonation, and trust flags (including `-s` and split/equals long
forms). It is compiled through the separate `compileOperatorKubectlCommand` entry point and uses the
bounded kubectl-read policy.

`compileBoundedCommand` accepts only `ClusterCommand` plus hidden-constructor `SubprocessEnv`; it
does not accept executable paths, argv, cwd, or environment overrides. It resolves every exact
required tool through `HostConfig.hostToolPath` and rejects empty or nonabsolute values before
minting the opaque `BoundedCommand ClusterCommand`. `SubprocessEnv` owns manifest-derived `PATH`,
absolute `HOME`/`TMPDIR`, and the three repo-local Helm homes. Repository cwd and Kind
`KUBECONFIG` are projections of the closed rendered command, not caller choices.

Only `BoundedCommand command` reaches `runBoundedCommand`. One required total deadline encloses
session acquisition, every attempt, and retry backoff. Through public
`System.Process.createProcess`, the parent self-execs one anchor with `close_fds = True`,
`create_group = True`, an explicit environment, and ordinary `CreatePipe` standard streams. That
freshly executed anchor starts and reaps the supervisor through the same public API. The supervisor
begins inside the anchor group and the self-exec pin begins inside the supervisor group; each
provisional PID/group/birth identity is forwarded to and reobserved by the parent before an opaque
custody acknowledgement permits that helper to detach. The isolation point is inside the helper,
so concurrently executing parent commands cannot inherit each other's protocol handles. All helper
links carry total JSON messages in fixed-maximum, eight-hex-digit length-prefixed frames over
standard streams; input and output bytes are base64 inside those bounded frames.

Hidden `SessionProgram` constructors and a rank-2, linearly consumed session allow only
`AnchorReady` -> `SupervisorReady` -> `LeaseDurable` -> `TargetRunning`. The parent durably
publishes a version-5 activity lease with exact final anchor, supervisor, and pin identities plus
shared kernel lifetime protection before
spending the one-shot start authority. It records the anchor under legacy `command*`, the supervisor
under legacy `watchdog*`, and the exact self-exec pin under compatibility
`targetGroupLeader*` keys; version-1 and version-2 records remain decode-only recovery inputs.
Before writing that payload, a bounded, fsynced incoming-intent filename records the same exact
owner/anchor/supervisor/pin identities. Legacy encodings remain decodable; protected current
common-boot and fixed-width distinct-boot encodings use version 6, so recovery can classify an
empty/truncated prewrite without PID-only inference. After the pin acknowledges its retained state, the supervisor owns the sole
public `System.Posix` private-pipe and fork boundary. The target begins in the supervisor group
behind an inner gate, moves into the recorded pin group, and cannot execute until its
supervisor-owned PID is observed in that group. The arbitrary target is retained and reaped by its
designated supervisor; it is not misrepresented as a persisted birth identity. The target then
calls `executeFile` directly. A close-on-exec
report pipe makes exec success observable independently of exit status, so target setup/exec failure is
`CommandFailedKernel` while a real target exit 126 or 127 remains `CommandFailedFatal`. Parent EOF,
timeout, exception, cancellation, and dead-owner recovery force cleanup, boundedly reap every owned
child through its designated owner, and prove the recorded anchor, supervisor, and pin-led target groups
absent before removing the lease. Malformed or unverifiable state fails closed.
Provisioning and smoke work use a separate `ProvisioningGrant` with a timeout, resident-memory
ceiling, and output bound; they do not receive a module-wide exemption from inference or command
enforcement.

## Validation

The contract is proved by:

- reflected-schema tests reject flat/tagged representations and round-trip every
  generated execution union;
- property tests reject zero quantities, incompatible resource/enforcer pairs, dangling graph
  references, oversubscription, live-envelope drift, coordinator routing without a compiled
  placement/daemon capability, and engine launch without `ExecutableModel`;
- integration coverage routes a configured but unavailable model to its engine member and
  checks the member's typed refusal before any inference process launches.
- coordinator and engine coverage proves empty, unknown, wrong-route, and malformed requests write
  or publish one terminal failed result before source removal/acknowledgement;
- bootstrap capability tests reject model identity, compiled URL, and timestamp drift before side
  effects, while API/negative tests prove no supported raw publisher remains;
- compiler properties reject cross-family topic reuse, and non-ASCII substrate metadata
  round-trips through explicit UTF-8 emission and Dhall decode;
- negative compile fixtures cannot call routing or launch functions with raw configuration;
- generated host-schema tests round-trip the proper retry and failure unions plus every one of the
  36 command-policy fields;
- command-policy refinement rejects zero and overflow, while negative compile fixtures cannot
  construct `BoundedCommand` directly or pass executable/argv/cwd/environment data to its compiler;
- command-kernel tests prove exact required-tool validation, total-deadline retry behavior,
  allowlisted read-only operator kubectl compatibility, and process-group descendant
  cleanup/reaping;
- independent authority controls reject payload reminting, deferred/nested `IO`, existential or
  mutable-reference capture, and child-thread escape; nominal indices alone do not prove these
  lifetime properties. Each negative has a valid compile control, and runtime brackets prove
  actual held-condition and cleanup behavior;
- runtime tests refuse readiness when the selected mechanism is absent, ineffective, or weaker than
  the strength the plan declares for its lane;
- the installed ceiling is proved by reading both its soft and hard values back inside the process
  the limit binds, after the image is replaced and before a weight is loaded, and comparing them with
  the quantity the plan installed; a limit that was written is a different claim from a limit the
  running image is bound by, and only the second is evidence;
- cohort calibration exercises the lane's authored prevention mechanism with a real engine and is
  retained as validation evidence rather than represented by an authored observation constructor;
- adversarial Apple, Linux CPU, and CUDA tests exceed each declared ceiling and observe a typed,
  terminal per-request failure naming the breached resource and the observed footprint, while the
  host and daemon remain alive;
- required CUDA cases execute in the actual GPU-enabled engine workload and retain positive
  device observations. Missing tooling, fixture timeout, skip, absent result, or cleanup failure
  cannot close that gate; the ordinary outer launcher need not have device access;
- production `System.Process` use is confined to the bounded command, capped engine, fixed
  public-tool observer, and bounded provisioning kernels, plus the CLI-passthrough and host-tool
  surfaces that remain explicitly exempt;
- the raw-spawn exemption set remains narrow: every exempt module is named with its exact design
  decision, and whole-token matching includes `withCreateProcess`;
- the machine-independent gates plus the selected accelerator and `linux-cpu` gates pass.

## Placement conformance

The runtime derives the required CPU, MPS, or CUDA backend from the admitted Python placement and sends it with the memory budget and execution shape. The adapter checks availability before loading weights and observes the backend used by the completed operation. The daemon accepts a successful response only when its worker PID, backend, and weight-inventory digest match the launched process and the cache generation under lease.

The sealed Apple llama.cpp and whisper.cpp invocations request Metal. The daemon checks full llama.cpp layer offload and a nonzero Metal compute buffer at the native launcher's trace level. Whisper reports its selected inference backend in the same child's diagnostics. The MLX worker selects Metal before loading weights and reports the backend after synchronizing generation. llama.cpp and whisper.cpp use their explicit CPU profiles on Linux.

The placement trace records the request, model, adapter, daemon and worker processes, admitted resources, observed backend, and weight-inventory digest. Calibration checks the trace against the routed result and the inventory read from MinIO. The Apple calibration also checks the daemon's PID after broker reconciliation. The Linux calibration exercises a typed live cgroup headroom refusal and checks that the result is published before the batch is acknowledged.

## Cross-References

- [Configuration Doctrine](configuration_doctrine.md)
- [Bounded Inference Memory](bounded_inference_memory.md)
- [Managed State Transitions](managed_state_transitions.md)
- [Runtime Modes](runtime_modes.md)
- [Daemon Topology](daemon_topology.md)
- [Realness Contract](realness_contract.md)
