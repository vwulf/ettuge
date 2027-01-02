import Ledger
import Ele.Abort
import Ele.Ahead
import Ele.Async
import Ele.BatchingLaws
import Ele.Cache
import Ele.Chan
import Ele.Clock
import Ele.Core
import Ele.Emit
import Ele.Env
import Ele.Examples
import Ele.Files
import Ele.Linearize
import Ele.KeywordsOnDisk
import Ele.Journal
import Ele.Lines
import Ele.Meter
import Ele.ChanSched
import Ele.Nearest
import Ele.OnDisk
import Ele.Progress
import Ele.RandomAccess
import Ele.Resource
import Ele.Sandbox
import Ele.Sealed
import Ele.Keep
import Ele.Cluster
import Ele.Retry
import Ele.Row
import Ele.Scope
import Ele.Sse
import Ele.TraceLaws
import Ele.TracePure
import Ele.TraceSched
import Ele.Var
import Ele.Vectors
import EleAi.Audio
import EleAi.Lookup
import EleRlm.Calls
import EleRlm.Coverage
import EleRlm.Plan
import EleRlm.Rlm
import EleTts.Metered
import EleTts.Script

/-! The claims of this package in the stack's ledger, checked as it builds:
[`../ledger`](../ledger). -/

area "Ele, fibers"

claim "Every run of the pure scheduler is one of the schedules of the trace model" proved
    Ele.Trace.traced_replays
claim "Every program on the pure scheduler comes to a stop, and no fiber starves" proved
    Ele.Trace.traced_ends Ele.Trace.turn Ele.Trace.pass_none
claim "In a finished run, every finalizer was started exactly once" proved
    Ele.Trace.finalizers_once Ele.Trace.traced_finalizers_once
claim "A timeout ends by its deadline, on the virtual clock and one fiber" proved
    Ele.Clock.timeout_by_deadline
claim "A timeout as a race of fibers ends by its deadline, if the finalizers in it neither sleep nor fail" proved
    Ele.Trace.timeout_by_deadline Ele.Trace.timeout_by_deadline_chan
claim "`collectAll` answers in order, or with its first failure, on every schedule" proved
    Ele.Trace.EndsIn.collectAll Ele.Trace.EndsIn.replayed Ele.Trace.EndsIn.run Ele.Trace.EndsIn.run_chan
claim "`collectAll` takes as long as its slowest child" tested exe "ele-props/ele-props"
claim "A semaphore of *k* permits admits at most *k*, and loses none to an interruption, on every schedule" proved
    Ele.Trace.permits_kept Ele.Trace.permits_bound Ele.Trace.permits_back
claim "Every run of the scheduler with channels (`Chan.run`) is one of the model's schedules, and comes to a stop" proved
    Ele.Trace.chan_replays Ele.Trace.chan_ends
claim "When a run with channels is stuck, no two of the fibers left could serve each other" proved
    Ele.Trace.chan_stuck

area "Ele, runtime"

claim "Every run on real threads replays on the trace model" tested
    exe "ele-props/ele-props" step "ele-soak.yml"
claim "The recorder writes down what happened, in time" trusted "it runs in `IO`, outside Lean's logic"
claim "Lean's tasks, `IO.Ref` and stop tokens do what their documentation says" trusted
    "they are not Lean code that can be reasoned about"

area "Ele, handlers"

claim "The pure `Files` and `Http` handlers obey the rules of the model" proved
    Ele.Trace.memory_follows Ele.Trace.served_follows
claim "The real `Chan`, `Files`, `Clock`, `Random`, `Var` and `Http` handlers obey them" tested
    exe "ele-props/ele-props"
claim "A normalized path, and the temporary file beside it, stays inside the jail" proved
    Ele.Files.Path.normalize_safe Ele.Files.Place.beside_dir
claim "No link on the disk leads out of the jail" tested
    guard "ele/Ele/FilesExamples.lean"
    step "ele-check.yml" "Jailed filesystem MCP server survives a traversal suite"
claim "What is written to a file at a position is read back, and the rest of the file stays as it was, in the model" proved
    Ele.RandomAccess.Bytes.slice_splice Ele.RandomAccess.Bytes.slice_splice_apart Ele.RandomAccess.runMemory_write_read
claim "A real file, read through the system's cache or past it, answers as that model" tested exe "ele-props/ele-props"
claim "A cache of any size, with any rule for what to keep, changes no answer and keeps its size" proved
    Ele.Cache.find?_holds Ele.Cache.insert_holds Ele.Cache.insert_size Ele.Cache.find?_size Ele.Cache.through_eq
claim "A value just put in a cache is there, and the one dropped for it was the least worth keeping" proved
    Ele.Cache.insert_finds Ele.Cache.evict_least Ele.Cache.insert_synced Ele.Cache.find?_synced Ele.Cache.erase_synced
claim "A hint to fetch ahead changes no result, and no more results are kept than allowed" proved
    Ele.Fetch.run_hint Ele.Ahead.push_size Ele.Ahead.take_size
claim "Every block that a text's beginning is found in is right for that text, whichever way it is looked up, and no hash is trusted" proved
    Ele.Prefix.find_spec Ele.Prefix.add_spec
claim "Many texts written at once in one bounded memory: each gets what it would get alone, whatever the lookup and the order, also after a pause" proved
    Ele.Batching.Reach.alone
claim "All of them are finished, once each, within a number of steps known beforehand" proved Ele.Batching.Reach.all_done
claim "No block in use is free, and a block that a pass writes to is in one text's table only" proved
    Ele.Batching.Reach.good Ele.Batching.fill_spec
claim "Threads that work ahead at once get the right values and do no piece of work twice" tested exe "ele-props/ele-props"
claim "The search for the nearest returns the k best of all, best first, and there is no other right answer" proved
    Ele.Nearest.search_best Ele.Nearest.search_complete Ele.Nearest.best_unique Ele.Keywords.search_best
claim "The dot products in C, exact and rough, give the sums that their definitions give, on any bytes" tested exe "ele-props/ele-props"
claim "Vectors are compared by their exact dot product, which cannot overflow, and none that is closer is left out" proved
    Ele.Vectors.dot_exact Ele.Vectors.nearest_best
claim "A row added to a table of vectors is read back, the others stay as they were, and the table survives its file" proved
    Ele.Vectors.at_pushRow Ele.Vectors.decode_encode
claim "Searching a table of vectors in its file, part by part, gives the same answer as searching it in memory" proved
    Ele.Vectors.Layout.runMemory_nearest Ele.Vectors.Layout.runMemory_layout Ele.Nearest.merge_scan
claim "A copy of the table at 4 bits a number says a score that no row exceeds, and the search that skips rows by it gives the same answer" proved
    Ele.Vectors.Rough.upper_ge Ele.Vectors.Rough.of_holds Ele.Vectors.Layout.runMemory_rough Ele.Vectors.Layout.runMemory_skipping
claim "The pieces of that copy, written one after another, are the copy of the whole table" tested exe "ele-props/ele-props"
claim "It does so on real files too, with several threads at once, and a table that was cut short is refused" tested
    exe "ele-props/ele-props"
claim "A file of records gives back the records that were written" proved Ele.Records.runMemory_get Ele.Records.runMemory_layout
claim "A journal opened after a crash in the middle of a write holds what was there before, or that and the new entry" proved
    Ele.Journal.open_after_crash Ele.Journal.entries_cut Ele.Journal.entries_whole
claim "So does a real file, also if the last entry is damaged and not only cut short" tested exe "ele-props/ele-props"
claim "The keyword search in a file gives the same list as the one in memory, to the last bit of every score" proved
    Ele.Keywords.runMemory_search Ele.Keywords.runMemory_ask Ele.Keywords.runMemory_directory
claim "Records and word indexes written a piece at a time are the files that the proofs are about, and several threads may search them" tested
    exe "ele-props/ele-props"
claim "Rounding a vector to 16 bits a number leaves the order of the passages as it was" open
    "the order is exact for the rounded vectors; what rounding does to close scores is not bounded by a proof"
claim "The line decoder in use is the one whose laws are proved" tested exe "ele-props/ele-props"
claim "`Http` over TLS and real networks" open "the checks use plain HTTP to a server on the same machine"
claim "libcurl, and the C bindings to it and to the system's file calls, are correct" trusted "C code; the tests exercise it"

area "Ele, containers"

claim "A program performs no operation that its effect row does not allow" proved
    Ele.Pending.uses_le Ele.Pending.uses_offline Ele.Pending.uses_no_files Ele.Pending.uses_named
claim "Without the network in the row, a container is told to have none; without files, to show none" proved
    Ele.Sandbox.offline Ele.Sandbox.no_files Ele.Sandbox.read_only Ele.Sealed.offline Ele.Sealed.no_files
claim "Nothing that a job says becomes an option of the container engine" proved
    Ele.Sandbox.Spec.options_known Ele.Sandbox.Spec.argv_split Ele.Sandbox.Bind.fields_render
claim "Code in a container does not get out of it, under Docker's own runtime and gVisor's" tested
    step "ele-check.yml" "Code that tries to leave its container"
    step "ele-check.yml" "The same under gVisor"
claim "Docker and gVisor do what their options say" trusted "the tests try it, on the attempts we thought of"

area "Ele, on a cluster"

claim "The loop that keeps programs running never stops one too many, also in an update, whatever fails and whenever it is killed" proved
    Ele.Keep.never_below Ele.Keep.keep_safe
claim "Nor does it ever run more than an update has room for" proved Ele.Keep.never_above Ele.Keep.keep_safe
claim "Once failures stop it settles: what runs is what is wanted, and it does nothing more" proved
    Ele.Keep.settles Ele.Keep.settled Ele.Keep.settled_plan Ele.Keep.keep_settles
claim "On a cluster too, a program with neither the network nor a service in its row has its pod's network cut before it starts" proved
    Ele.Cluster.App.offline Ele.Cluster.App.no_rights Ele.Sealed.app_offline
claim "By the rules its pod is given, every connection that a program without the network starts goes to a service that its row names, and nothing else leaves but answers from the ports it serves on" proved
    Ele.Sealed.app_reaches Ele.Sealed.app_quiet Ele.Gate.leaves Ele.Gate.starts Ele.Gate.enters Ele.Cluster.App.gated Ele.Pending.uses_reach
claim "A program is no service that its row does not name" proved Ele.Sealed.app_serves Ele.Pending.uses_serves
claim "On a real cluster an Ele program is a service that two others share, can be called on its port only, and can call nobody, also from that port" tested
    step "ele-check.yml" "An Ele program as a service on a cluster"
claim "Those rules mean to nft and to the kernel what they mean in the proof" trusted "the tests try nine addresses in eight ways"
claim "On a real cluster two programs with different datasets share a model server, and neither they nor a program made to get out reach anything else" tested
    step "ele-check.yml" "Services on a cluster"
claim "A program's pod asks for the secrets that its row names, and no others" proved
    Ele.Sealed.app_holds Ele.Cluster.App.holds_only Ele.Pending.uses_secrets
claim "If a program's look at its secrets finds nothing wrong, those that are there are the ones it asked for" proved
    Ele.Secret.wrong_none
claim "On a real cluster a key reaches the program that names it, and is not in its log, its image, its record or its pod's description" tested
    step "ele-check.yml" "Secrets on a cluster"
claim "A program does not give away a key that it was given" open "a key prints as hidden, which prevents accidents only"
claim "A service keeps its address for as long as programs use it" open "it is looked up when a program is deployed"
claim "A program's pod shows it the datasets that its row names, read only, and nothing else" proved
    Ele.Sealed.app_shows Ele.Sealed.app_claims Ele.Sealed.no_files Ele.Sealed.no_data
claim "If a program's look at what is mounted finds nothing wrong, every dataset it needs is there, and all are read only and were asked for" proved
    Ele.Dataset.wrong_none Ele.Dataset.wrong_none_all
claim "On a real cluster two programs share a drive and each reads only its own dataset, and a wrong, linked or writable folder stops a program" tested
    step "ele-check.yml" "Datasets on a cluster"
claim "Datasets on a network drive such as NFS" open "the checks use a folder of the cluster's own machine"
claim "On a real cluster, killed programs come back, an update keeps the promised number serving, and a pod without the network reaches nothing" tested
    step "ele-check.yml" "Programs kept running on a cluster"
claim "Kubernetes does an action at once or never, and there is one loop per app" trusted "a request that arrives late, after the loop gave up on it, is not in the model"
claim "A copy that serves also answers requests" open "a service counts as serving once its port has been listened on for five seconds, any other program once it has run so long"

area "EleAi"

claim "Model loops are bounded, answers are typed, streams are cut or retried as documented" tested
    step "ele-check.yml" "Streams that are cut (ele-ai ask --stream)"
    step "ele-check.yml" "Retries under injected 429s, through two providers"
claim "Every citation of `Lookup.answer` is a passage that the search found, with a quote that stands in it" proved
    EleAi.Lookup.Cite.isFound EleAi.Lookup.Cite.enough EleAi.Lookup.Cite.inText
claim "`Lookup.answer` asks the model at most once, and once more if it may answer from memory" proved
    EleAi.Lookup.answer_calls EleAi.Lookup.answer_nothing
claim "The cited sentence supports the answer" open
    "measured in lmproof-search on questions with known answers"
claim "`AI.chat` makes at most its number of model calls" open
    "bounded by its fuel; no theorem states it yet"

area "EleTts"

claim "The plan keeps every turn once, in order, within the provider's limit on speakers" proved
    EleTts.plan_flatten EleTts.plan_atMostTwo EleTts.plan_one
claim "Audio passes through the native transport unchanged" tested
    step "ele-check.yml" "Speech through the native transport (fake OpenAI and Gemini speech servers)"

area "λ-RLM"

claim "At most *k*ᵈ leaves, which read the text once, in order" proved EleRlm.leaves_le EleRlm.flatten_leaves
claim "The walk makes the calls that the tree predicts" proved EleRlm.phi_walk_calls
claim "The same from call sites down to model calls, with retries of typed answers and in parallel" open
    "a typed call may take several completions"
claim "Recorded runs give the same answer and count of calls" tested
    step "ele-check.yml" "Cassettes (record, replay with no server, replay committed sessions)"

paper "ele-paper"

result "Proposition 2.5" "Monad laws" proved
    Ele.Pending.pure_bind Ele.Pending.bind_pure Ele.Pending.bind_assoc
result "Lemma 3.2" "Removal is derivable" proved (by_def Ele.Remove.head) (by_def Ele.Remove.tail)
result "Theorem 4.2" "β-law" proved Ele.Pending.handle_send_bind Ele.Pending.handleS_send_bind
result "Theorem 4.3" "Fusion" proved Ele.Pending.handle_bind
result "Theorem 4.4" "Commutation" proved Ele.Pending.handle_bind_ret
result "Lemma 5.2" "Handling a failure" proved Ele.Abort.handle_fail
result "Theorem 5.3" "Laws of Abort" proved
    Ele.Abort.fail_bind Ele.Abort.run_fail_bind Ele.Abort.run_pure Ele.Abort.recover_fail
    Ele.Abort.tryCatch_fail_bind Ele.Abort.tryCatch_pure Ele.Abort.mapError_fail Ele.Abort.orElse_fail
    Ele.Abort.fold_fail
result "Theorem 5.4" "Laws of Env" proved Ele.Env.run_get_bind Ele.Env.run_bind
result "Theorem 5.5" "Laws of Var" proved Ele.Var.run_set_get Ele.Var.run_set_set Ele.Var.run_update
result "Theorem 5.6" "Laws of Emit" proved Ele.Emit.runFrom_emit_bind Ele.Emit.runForeach_emit_bind
result "Theorem 6.2" "Release on success and on failure" proved
    Ele.Resource.ensuring_pure Ele.Resource.ensuring_fail_bind Ele.Resource.acquireRelease_fail
    Ele.Resource.acquireRelease_acquire_fail
result "Theorem 6.4" "Laws of scopes" proved
    Ele.Scope.run_ensure_pure Ele.Scope.run_ensure_fail Ele.Scope.run_ensure_ensure
result "Theorem 6.5" "Exactly once, newest first" proved
    Ele.Scope.run_ensureAll_pure Ele.Scope.run_ensureAll_fail
result "Theorem 7.2" "A timeout ends by its deadline" proved Ele.Clock.timeout_by_deadline
result "Theorem 7.3" "Retries are bounded" proved Ele.Retry.retry_attempts Ele.Retry.retry_stop
result "Proposition 8.4" "Laws of the scheduler" proved
    Ele.Async.run_zero Ele.Async.run_pure Ele.Async.run_yield_bind Ele.Async.run_awaitAll_bind
    Ele.Async.run_sleep_bind
result "Theorem 8.5" "Handler order is the memory model" proved
    Ele.Examples.counter_shared Ele.Examples.counter_copied
result "Theorem 8.6" "Interruption" proved
    Ele.Async.interrupt_stops Ele.Async.stopped_over Ele.Async.stopped_ensuring
result "Proposition 8.9" "Laws of channels" proved
    Ele.Chan.run_make_recv Ele.Chan.run_send_recv Ele.Chan.run_bounded_full
result "Theorem 9.1" "The rate law" proved Ele.Gcra.admits_spaced
result "Theorem 11.3" "Laws of every trace" proved
    Ele.Trace.finalizers_once Ele.Trace.finalizers_inside_out Ele.Trace.final_completes
    Ele.Trace.interrupt_quiet Ele.Trace.joined_ended Ele.Trace.ended_children Ele.Trace.ended_silent
    Ele.Trace.sleep_long
result "Theorem 11.4" "The scheduler is a schedule" proved
    Ele.Trace.traced_replays Ele.Trace.traced_finalizers_once
result "Theorem 11.5" "Progress" proved
    Ele.Trace.traced_ends Ele.Trace.traced_result Ele.Trace.pass_none Ele.Trace.turn
result "Theorem 11.6" "The scheduler with channels" proved
    Ele.Trace.chan_replays Ele.Trace.chan_finalizers_once Ele.Trace.chan_ends Ele.Trace.chan_stuck
result "Theorem 11.7" "Semaphores" proved
    Ele.Trace.permits_kept Ele.Trace.permits_bound Ele.Trace.permits_back
result "Theorem 11.8" "Timeouts on the scheduler" proved
    Ele.Trace.timeout_by_deadline Ele.Trace.timeout_by_deadline_chan
result "Theorem 11.9" "Collecting over whole runs" proved
    Ele.Trace.EndsIn.collectAll Ele.Trace.EndsIn.replayed Ele.Trace.EndsIn.run Ele.Trace.EndsIn.run_chan
result "Proposition 11.10" "What the search finds replays" proved Ele.Trace.linearize_replays
result "Proposition 11.11" "Pure handlers obey the rules" proved
    Ele.Trace.memory_follows Ele.Trace.served_follows
result "Theorem 12.1" "Chunking does not matter" proved
    Ele.Lines.feed_append Ele.Lines.feed_chunks Ele.Lines.feed_lossless Ele.Lines.feed_no_lf
result "Proposition 12.2" "Comments" proved Ele.Sse.feed_comment
result "Theorem 14.2" "Normalizing never leaves the jail" proved Ele.Files.Path.normalize_safe
result "Proposition 14.3" "Temporary files" proved
    Ele.Files.Place.beside_dir Ele.Files.Place.path_beside Ele.Files.tmpLabel_inj
result "Proposition 17.1" "Files of records" proved
    Ele.RandomAccess.Bytes.slice_splice Ele.RandomAccess.Bytes.slice_splice_apart Ele.RandomAccess.runMemory_write_read
result "Theorem 17.2" "Caches" proved
    Ele.Cache.find?_holds Ele.Cache.insert_holds Ele.Cache.insert_size Ele.Cache.insert_finds
    Ele.Cache.evict_least Ele.Cache.run_get_hit
result "Proposition 17.3" "Hints" proved Ele.Fetch.run_hint Ele.Ahead.push_size
result "Theorem 18.1" "Batching" proved
    Ele.Batching.fill_spec Ele.Batching.Filled.fits Ele.Batching.Reach.alone Ele.Batching.Reach.all_done
result "Theorem 19.2" "Exact search" proved Ele.Nearest.search_best Ele.Nearest.best_unique
result "Proposition 19.3" "Rough copies" proved
    Ele.Vectors.Rough.upper_ge Ele.Vectors.Rough.upper_eq Ele.Vectors.Rough.of_holds
result "Theorem 19.4" "The same list" proved
    Ele.Vectors.Layout.runMemory_nearest Ele.Vectors.Layout.runMemory_skipping Ele.Keywords.runMemory_search
result "Theorem 20.1" "What reaches the engine" proved
    Ele.Pending.uses_le Ele.Sandbox.offline Ele.Sandbox.no_files Ele.Sandbox.read_only
    Ele.Sandbox.Spec.options_known Ele.Sandbox.Spec.argv_split Ele.Sandbox.Bind.fields_render

paper "eletts-paper"

result "Theorem 3.2" "Chunking" proved EleTts.chunk_flatten EleTts.chunk_ne_nil EleTts.chunk_atMostTwo
result "Theorem 3.5" "Plan" proved
    EleTts.plan_flatten EleTts.runs_flatten EleTts.runs_one EleTts.plan_ne_nil EleTts.plan_atMostTwo
    EleTts.plan_one
result "Proposition 6.1" "Requests per chunk" proved EleTts.TtsConfig.schedule_limit Ele.Retry.retry_attempts
result "Theorem 7.1" "Audio" proved EleAi.Wav.header_length EleAi.Wav.wav_size EleAi.Wav.join_size

paper "rlm-paper"

result "Lemma 3.2" "Cutting into chunks" proved
    EleRlm.flatten_chunksOf EleRlm.length_le_of_mem_chunksOf EleRlm.ne_nil_of_mem_chunksOf
result "Lemma 3.3" "Count" proved EleRlm.length_chunksOf_le
result "Lemma 3.5" "Ceiling" proved EleRlm.le_mul_pieceSize EleRlm.pieceSize_le
result "Theorem 3.6" "SPLIT" proved EleRlm.flatten_split EleRlm.length_split_le EleRlm.length_lt_of_mem_split
result "Proposition 4.2" "Termination" proved (by_def EleRlm.build)
result "Theorem 4.3" "Leaves" proved EleRlm.flatten_leaves EleRlm.length_le_of_mem_leaves
result "Lemma 5.2" "The planned depth is enough" proved EleRlm.le_pow_self EleRlm.le_depth
result "Theorem 5.3" "Leaf bound" proved EleRlm.leaves_le_pow
result "Corollary 5.4" "Theorem 1 of λ-RLM" proved EleRlm.leaves_le
result "Proposition 7.1" "Termination of φ" proved (by_def EleRlm.phi)
result "Lemma 10.2" "Within the subtree" proved EleRlm.synthScopes_within EleRlm.synthScopesList_within
result "Lemma 10.3" "No sibling covers all" proved EleRlm.synthScopesList_proper
result "Theorem 10.4" "Only the root speaks for the whole" proved
    EleRlm.phi_scopes EleRlm.phi_node_scopes_proper
result "Theorem 11.1" "The walk is `execT`" proved EleRlm.run_mapTreeWith EleRlm.run_mapChildren
result "Theorem 11.2" "φ's calls match the tree" proved
    EleRlm.leafCalls_execT EleRlm.synthScopes_execT_sublist EleRlm.length_execT EleRlm.phi_walk_calls

paper "lookup-paper"

result "Theorem 3.2" "Exact search" proved Ele.Nearest.search_best Ele.Nearest.best_unique
result "Theorem 3.3" "What is searched for" proved
    Ele.Vectors.dot_exact Ele.Vectors.nearest_best Ele.Keywords.search_best
result "Proposition 3.4" "The stored vectors" proved Ele.Vectors.decode_encode
result "Proposition 5.2" "Quotes" proved
    EleAi.Lookup.flatten_sentences EleAi.Lookup.Rule.quote_infix
result "Theorem 5.3" "Calls" proved EleAi.Lookup.answer_calls EleAi.Lookup.answer_nothing
