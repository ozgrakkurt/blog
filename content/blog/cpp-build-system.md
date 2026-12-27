+++
title = "Building a C++ Build System with C++ Modules Support"
date = 2026-12-27
draft = false
toc = false
images = []
tags = ["untagged"]
+++

This blog post is a soup of ideas and points that I found important while implementing a build system. I expect it will be interesting to people that
 want to implement build systems or people that are interested in build systems.

I have been using [cmake with ninja](https://github.com/ozgrakkurt/zx-old/tree/bfc067fc0bbbf85be963de0c8e5f28c5f829d23d/kit)
and [python script with ninja](https://github.com/ozgrakkurt/zx-old/tree/bfc067fc0bbbf85be963de0c8e5f28c5f829d23d/shin) configurations to organize my C/C++ code.

It was fine for some time but then making progress on the C++ project got tough because of skill issues, so I started reading random stuff online to pass time instead
of working. Then I found out about C++ modules, read about them in [clang docs](https://clang.llvm.org/docs/StandardCPlusPlusModules.html). I thought I should waste
some time making a build system so I could avoid working on the actual project I was supposed to work on.

Source code for this project is on [github](https://github.com/ozgrakkurt/zxbs).

This build system is currently only used for building my C++ project, source code for that project is also on [github](https://github.com/ozgrakkurt/zx).

### 1) Goals

This section describes what my expectations were from this build system. You can skip to later sections if you are only interested in the technical implementation.

There were features that I really wanted but couldn't get with the setup I had before:

- Fixed directory structure so I don't have to list source file names in project files like `CMakeLists.txt`. What I wanted
turned out to be basically how you would setup a rust monorepo using cargo.
- Proper C++ modules support.
- Configure system (like cmake) and build (like ninja) merged into one binary/command like what you get with cargo. It is just a worse experience to have to use
multiple commands to do things.

Some other features that I wanted:

- Automatic fuzz test corpus/input/output directory integration.
- Easy setup for building the project with fuzz instrumentation and running fuzz tests in parallel with time limits.
- Command for outputting optimized and annotated assembly so I could inspect what machine code the compiler was generating for certain parts of code. Similar
to using [godbolt](https://godbolt.org/) but that doesn't scale with a large project since files start depending on each other and project uses a lot of flags
so it becomes super annoying to copy the code to godbolt web ui.
- Built-in command for running clang-format on the whole codebase. This is possible with a sh or makefile by using glob paths on clang-format but I found it janky.
- Visual build profiling output so I could precisely see what was taking the most time and why. This is already possible with ninja by using [external scripts](https://github.com/nico/ninjatracing)
but it is nicer to have it integrated into the build system directly.
- Abstract away the C++ compiler/linker flag config so I can just set/remove flags on the build system commandline and it manages the flags in the background. This is
easy for my usecase because I have a very specific setup.
- .. More features came up when I started using the build system but I can't remember them all here.

My usecase is very specific:
- I build/run code only on x86_64 linux on AMD ZEN cpus.
- Don't include any external code in the build.
- Only static linking and non-PIE build.
- I don't link any libc or include any standard headers.
- Only expect the code to be compiled with recent clang versions.
- I don't use any c++ features except templates and namespaces.
- I don't use any `#define` macros.
- .. Probably other specifics that I can't remember now.

These requirements obviously don't fit majority of c++ projects so I don't expect this build system to be useful to other people as a product.
I do think the technical specifics and the perspective of the project will be useful to other people that want to implement build systems.

### 2) Language

This section goes over the language choice for implementation and the effects of it. You can skip to next section if you are only
interested in how the build system actually works.

I considered using zig, python, go, rust and c++ for this.

My favorite language to write is zig, but it is unfortunately unstable so I don't use it for anything.

Didn't use python because it is slow and I don't like writing it.

I tried go and it was great for a bit, but I started to find it insufferable to write as the project got bigger.

I thought about using C++ since that is what I want to use in the end. But I don't want use "std C++", I want to write my kind of C++.
But I need the build system to write my kind of C++.
Also the reason to use C++ (for me) is the low level control I get.
But this is a build system and not a database, it doesn't require low level memory handling or IO optimizations,
especially since it will use clang and clang is a bit (?) heavy/slow.

So I decided to use rust since I know how to write it and I know it fits my goals well enough.

Rust has some other annoying features even when performance/control isn't that important:
- It does unwind on panic which means a panicking thread won't stop the whole program or make a test fail.
- Lifetimes.
- Templates can increase machine code size a lot.
- Including dependencies might pull-in 50 other dependencies which makes build times longer and output
  machine code bigger.
- The fuzzing setup is janky because it needs a subfolder, and it needs the nightly toolchain. It is also not possible
to run all targets in parallel with a single command.

We can make it abort on panic which means a panic in a thread will shutdown the entire program, which is obviously
what anyone would want in a program (?)

It is a bit harder to implement `panic = abort` for tests since it requires nightly toolchain, but it is possible to do
so I implemented it. Having tests unwind is bad because some code that exits with an error message on regular build will hang
the test instead of exiting with an error message which will make the developer confused. You can read more about how to do this
in the tracking issue on [github](https://github.com/rust-lang/rust/issues/67650).

I just use `Box::leak` to avoid some annoying lifetime issues, It is ok to leak memory since this is a build system that runs in a small amount of time and exits.
The behavior is effectively the same with using `Arc` or `Rc` for it.

It was fairly easy to use an LLM to find what templates were blowing up the machine code size and fix it by using `Box<dyn Any>`. In my
case it was because I was instantiating `crossbeam` channels with multiple types so doing [this](https://github.com/ozgrakkurt/zxbs/blob/main/src/thread_pool.rs#L32) fixed it.
In general I find using templates is a bad idea except in containers like a HashTable or a Vector.

I was careful to not include dependencies like `clap` or `serde` from the start so dependency management wasn't too big of an issue.
The main issue I got was because of `serde-json` including `serde` which increased the machine code size considerably. I was able to switch
to [nojson](https://github.com/sile/nojson) to fix this.

I don't have a solution for the `fuzz` subfolder problem, I just made (with an LLM) a [develop.sh](https://github.com/ozgrakkurt/zxbs/blob/1ea60909116d6abcbe0f31651cf8e1f0f026a89b/develop.sh)
that runs update/fmt/clippy/test etc. in both the root project folder and the fuzz folder so this wasn't too much of an issue. That script also has functionality
to run the fuzz tests with a time limit and in parallel.

### 3) Usage

The user perspective of the build system is explained in the [README of the codebase](https://github.com/ozgrakkurt/zxbs).

### 4) C++ Modules

[Clang documentation](https://clang.llvm.org/docs/StandardCPlusPlusModules.html) is great for understanding what C++ modules are and what
problems they are supposed to solve.

Even after reading that document, it is hard to materialize a plan for compiling a project. For me, the main difficulty was because the
modules depend on each other and need to be built in-order.

When compiling a project with header files, the build order doesn't matter at all, everything can be compiled in parallel.
If there is caching involved, It is possible to instruct the compiler to give a list of header dependencies for a '.cc/.cpp' file so
the cache can be invalidated if any depended-on header file was modified since last compile.

With modules, we have to have a strict dependency graph of the project so we can compile it in-order. This can be implemented using `clang-scan-deps` program
as described in the clang documentation. This still leaves dependency graph discovery, validation and handling to the build system. Calls to `clang-scan-deps` also have
to be cached since it has terrible performance.

Modules completely replace header files for my c++ project but it might not for other projects since they don't export macros.

There are two ways of compiling cpp modules using clang as described in the [docs](https://clang.llvm.org/docs/StandardCPlusPlusModules.html#remember-that-module-units-still-have-an-object-counterpart-to-the-bmi).
I implemented [this scheme](https://github.com/ozgrakkurt/zxbs/blob/1ea60909116d6abcbe0f31651cf8e1f0f026a89b/src/command.rs#L18) because it was more performant in my experiments.

### 5) Implementation

This section describes some parts of the implementation that I found important and challenging to implement.

The build roughly does these things in order:
- Read and validate configuration from CLI flags.
- Scan the source code directory to discover the source files and the dependency tree.
- Scan stage also has to figure out the output structure and build source hashes that will
  be used for caching.
- Plan what the build needs to execute. This includes:
  - Loading from cache.
  - Storing to cache.
  - Building object files from module (.cppm) files.
  - Building object files from c++ (.cc) files.
  - Archiving static libraries (.a).
  - Linking things together to create executables.
  - Running test executables.
  - Run binary target executables if the given command specifies to do that.
  - Run fuzz tests if the command specifies it.
- The plan stage has to create a list of commands that need to be run to implement these things
  and it has to build a dependency graph between these commands.
- Run the build commands in parallel to finish the build.
- Do a cleanup of temporary and expired files.

Next sub-sections will explain the specifics of the implementation. The writing here is limited so
I recommend reading some source code with it if you are interested in a specific part.

##### a) File IO and Parallelization

I first implemented parallel IO using async but realized it is a terrible idea because it introduces heavy dependencies and
doesn't make anything faster.

After removing the async idea, I decided on a system that is based on a simple [thread pool](https://github.com/ozgrakkurt/zxbs/blob/1ea60909116d6abcbe0f31651cf8e1f0f026a89b/src/thread_pool.rs).
This thread pool made it easy to implement pipelining and parallelization.

I was able to use this thread pool for both IO and CPU heavy workloads since I can spawn arbitrary number of tasks on it at a time and I set the
backing number of threads to a large number like 128.

One interesting thing about file IO was discovering how slow it is to delete a directory that contains a lot of sub-directories and other files.
This is relevant for cleanup and also relevant for this project since the build system clears the build output directory and starts from scratch on every build.
I ended up implementing a [parallel version of `std::fs::remove_dir_all`](https://github.com/ozgrakkurt/zxbs/blob/1ea60909116d6abcbe0f31651cf8e1f0f026a89b/src/directory.rs#L42).

##### b) Running Subprocesses

We have to run subprocesses to implement compilation, linking and running tests/binary-targets.

It is easy to do this via `std::process` but there is a problem:
- Subprocesses aren't automatically killed when the build-system process stops. This is particularly problematic for us because we
abort as soon as we encounter an error, reason for this approach is explained more in the [`Error Handling`](#d-error-handling) section.

We can work around this by making the compiler subprocesses write to a `*.<random>.tmp` file and rename that tmp file onto the target path after it is done.
This way if the build system is killed, the compiler subprocess writes to some random path and exits, the build system is dead at that point so the tmp file doesn't
end up affecting anything else.

This can be more of a problem for fuzz binaries running as subprocesses, this is because a fuzz binary might be configured to run for a very long time, we don't want to
have a bunch of orphaned fuzz processes using 100% cpu in the background. One way of implementing this is to use `prctl` syscall with `SET_DEATHSIG`
as implemented in my [C++ project](https://github.com/ozgrakkurt/zx/blob/1d8f7c3b58bb87b4b2ec5446b683748dcdc3d3e7/src/zx/lib/start.cc#L36).

We could do this `prctl` call by using `pre_exec` mechanism of `std::process::Command` in rust. But I didn't do this since it makes the runtime of the `Command` much longer. This is apparently
because it makes the implementation of the `Command` use different syscalls internally.

Since we can't do it using `prctl` in rust, we have to do it in C++ side. We also have to handle the case where parent stops and we are orphaned BEFORE we get to the code that calls `prctl`.

A simple way of implementing this is to know our real parents process id and check if our current parent process id is equal to initial parent process id after we call `prctl`. If parent id changed
then we immediately exit since our parent died before we called `prctl`.

This is not as easy as calling `getppid` before and after `prctl` call since we might be orphaned before we could get to the `getppid` call itself.

To avoid this, we make the build-system pass its PID to the subprocess using an environment variable. Then the subprocess C++ code can parse that PID and compare it with what `getppid` returns after it
calls `prctl`. This setup solves the dead fuzz subprocess problem.

##### c) Caching

This build system implements content hash based caching instead of modification time based caching. This is better as long as we can calculate these hashes fast enough.
You can read more about mtime vs hash caching [here](https://neugierig.org/software/blog/2022/03/n2.html).

The main advantage we have over modification time based caching is because we don't need to recompile if a file is changed from state s to s' and then changed back to state s.
The chained hash goes back to the previous value and we will have the artifact for that hash in the cache. The modification time always increases, so caching based on modification time
can't detect that it already cached this output and it doesn't need a recompile.

It is very simple to just hash the contents of the source files. The main issue is chaining these hashes so any build artifact can be associated with a chained hash which
will change if anything in the dependency chain changes. This way we can compare these chained hashes to see if a build artifact stored in the cache is stale.

The difficulty with chaining is just getting it correctly:
- A change that would change the output should cause a recompilation.
- A change that won't change the output shouldn't cause a recompilation.

Missing the first point can cause invalid output and missing the second point can cause performance issues.

A specific problem with the second point is to make some parts insensitive to ordering. For example, it doesn't matter what order we put some object files when archiving a `.a` file.
So the hash should be independent of the ordering of the hashes of the `.o` files.

This order insensitivity can be achieved by first collecting the hashes, then sorting them, and then hashing the sorted list. It can also be achieved by using addition or xor as a combinator for hashes
 but that [ends up being problematic](https://kevinventullo.com/2018/12/24/hashing-unordered-sets-how-far-will-cleverness-take-you/).

Another important point I found is to make caching transparent to the dependency graph handling. We could make the cache loads not depend on anything else even if the initial compilation
of that artifact depended on other artifacts. Doing this can be a problem if other parts of the code assume having artifact X ready means other artifacts Y0, Y1.. are ready. This assumption might be
because initially building X requires Y0, Y1 .. to be already built. In my case I just made cache loads have the same dependency graph as the initial compilation commands, could also consider fixing
the code that assumes that dependency ordering but that seemed a lot harder.

There is also other problems for avoiding cache corruption and keeping the cached artifacts in case of a program abort.
The details are implemented and explained in the [source code](https://github.com/ozgrakkurt/zxbs/blob/1ea60909116d6abcbe0f31651cf8e1f0f026a89b/src/cache.rs).

##### d) Error Handling

We want to panic as soon as we hit an error as described [here](https://neugierig.org/software/blog/2026/01/smallest-build-system.html).

This is a problem for testing since it is harder to test functions that panic on error. We alleviate this problem by having an `*_impl` function
that does return a `Result` and the wrapper function panicking on error. So we can test the inner `*_impl` function more thoroughly.

This is also a problem in rust because it does unwind on panic by default. The method to fix this issue was explained in the [`Language`](#2-language) section.

Aborting in the middle of the program also introduces problems with cache corruption or other corruption because of IO. We avoid this issue by
doing atomic writes using write+rename pattern. We also order our writes carefully so a crash in the middle of a build doesn't leave some invalid file
structure that will make next build fail.

We explicitly don't care about other failure modes, and just use regular `read/write` without direct_io or fsync calls.
This is because we don't expect things like power cuts to happen too much and the developer can just run `zxbs clean` in such a case and rebuild.
We also don't want to use `direct-io` because we are sharing OS page-cache with other processes like the compiler and the linker.

##### e) Build Performance Profiling

I was using ninja when I was initially thinking about this, then I found [this project](https://github.com/nico/ninjatracing). That project
outputs `chrome://tracing` formatted json files, I found that it is a nice enough format so I decided to use that format in this build system too.

If user requests a build profile, we just do some regular timing collection in the build system, construct the json file and write it at the end.

This feature is very important because it is used for optimizing the build system and it is also very important on the c++ side because the c++ projects
developer can view this profile to understand what part of code is causing compilation time blowup and change that code.

Having a generic `Command` abstraction as described in the [`Command Abstraction`](#g-command-abstraction) section is very useful to have a streamlined profiling system. Since every significant thing
the build system does is a `Command` we can measure and collect the timings in one place. [The implementation](https://github.com/ozgrakkurt/zxbs/blob/1ea60909116d6abcbe0f31651cf8e1f0f026a89b/src/tracer.rs) ends up being simple for what it is.

##### f) Dependency Graph

We have two dependency graphs, one between the different top level entries and between the submodules inside an entry.

For each graph, we want to check for recursion. For the submodule graph, we also want to validate that c++ `import a:b;` statements inside the code matches the understanding of the
build system so we don't have surprising errors.

It is straightforward to implement the recursion check using graph algorithms. We can also get the `import x;` info from c++ code using `clang-scan-deps` so the implementation
is straightforward but is a bit tedious.

##### g) `Command` Abstraction

We abstract all subcommands including the c++ compiler (clang), the linker, running test executables etc. inside a single interface that is called `Command`.

This makes us able to first construct a list of `Commands` and then execute them in a separate step that doesn't care about what the commands actually do. This means both the execution and the planning
steps will be simpler.

This also means we can add auxiliary features like timing of commands in a streamlined way. And it makes it possible to test the planning and execution code separately.

##### h) Library Implementation Files

Another issue we face is with the linkage semantics of C++ modules.

One might think we can put all code in module (.cppm) files and then just use them in c++ files to create executables and we are done.

But this is not the case. As an example, we need to implement `memcpy` and have it linked because we don't link with any libc implementation.
We can't just put a memcpy function in a module file, we need separate c++ files that are always linked in.

We require this feature to implement separate/parallel compilation too. The module files are included in the dependency graph so they have to be compiled in some order, but the
regular c++ files can be compiled in parallel as soon as all module files one depends on are compiled.

To implement this functionality, we put a `lib` folder under each entry and specify that these c++ files will always be built and linked-in unlike the module files.

This makes it possible to separate interface with implementation by putting the interface in the module file and impl in the `lib` folder. It also makes it possible to implement expected
functions like `memcpy` or `_start` inside these `lib` files.

##### i) Build Directory Locking

We need to have a lock so multiple build system runs don't cause race issues if the user accidentally runs a command in parallel while another one is running.

To solve this we just implement what cargo implements, code for this is [here](https://github.com/ozgrakkurt/zxbs/blob/1ea60909116d6abcbe0f31651cf8e1f0f026a89b/src/lock.rs).

##### j) Build Everything Always

Most build systems build things only when needed to achieve the requested output. So the build graph is calculated starting from the output.

We always build everything so we can calculate the build graph starting from the source directory. I feel like this difference made implementation easier.

This behavior is just because this is what I expect from the build system. I expect to clone a repo then run build and expect it to finish fast and to produce a binary that
I can use on my computer. It is also nice if it runs the tests while doing this so I am sure the binary can actually work on my pc. Of course the tests also need to be fairly fast
in order for this to be practical.

All of this works well together in my usecase since I expect the total build + test time to be less than 5 seconds (It is currently ~400ms on my computer for ~20k LOC).
