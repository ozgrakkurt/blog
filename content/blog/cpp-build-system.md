+++
title = "Building a C++ Build System with C++ Modules Support"
date = 2026-12-27
draft = true
toc = false
images = []
tags = ["untagged"]
+++

I have been using [cmake with ninja](https://github.com/ozgrakkurt/zx-old/tree/bfc067fc0bbbf85be963de0c8e5f28c5f829d23d/kit)
and [python script with ninja](https://github.com/ozgrakkurt/zx-old/tree/bfc067fc0bbbf85be963de0c8e5f28c5f829d23d/shin) configurations to organize my C/C++ code.

It was fine for some time but then making progress on the project got tough because of skill issues, so I started reading random stuff online to pass time instead
of working. Then I found out about C++ modules, read about them in [clang docs](https://clang.llvm.org/docs/StandardCPlusPlusModules.html). I though I should waste
some time making a build system, so I could avoid working on the actual project I was supposed to work on.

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
- .. Probably other specifics that I can't remember now.

These requirements obviously don't fit majority of c++ projects so I don't expect this build system to be useful to other people as a product.
I do think the technical specifics and the perspective of the project to be useful to other people that want to implement build systems.

### 2) Language

This section goes over the language choice for implementation and the effects of it. You can skip to next section if you are only
interested in how the build system actually works.

I considered using python, go, rust and c++ for this.

Didn't use python because it is slow and I don't like writing it.

I tried go and it was great for a bit but I started to find it insufferable to write after a couple of days.

I though about using C++ since that is what I want to use in the end. But I didn't use C++ because this is a build system and not a database, it doesn't require low
level memory handling or io optimizations, especially since it will use clang anyway and clang is a bit heavy (:

Rust has some other annoying features even when performance/control isn't that important:
- It does unwind on panic which means a panicking thread won't stop the whole program or make a test fail.
- Lifetimes.
- Templates can increase machine code size a lot.
- Including dependencies might pull-in 50 other dependencies which makes build times longer and output
  machine code bigger.
- The fuzzing setup is janky because it needs a subfolder, and it needs the nightly toolchain. It is also not possible
to run all targets in parallel with a single command.

We can make it abort on panic which means a panic in a thread will shutdown the entire program, which is obviously
what anyone would want in a program (:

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

I don't have a solution for the `fuzz` subfolder problem, I just made (with an LLM) a [develop.sh](https://github.com/ozgrakkurt/zxbs/blob/main/develop.sh)
that runs fmt/clippy/test etc. in both the root project folder and the fuzz folder so this wasn't too much of an issue. That script also has functionality
to run the fuzz tests with a time limit and in parallel.

### 3) Usage

The user perspective of the build system is explained in the [README of the codebase](https://github.com/ozgrakkurt/zxbs).

### 4) C++ Modules

[Clang documentation](https://clang.llvm.org/docs/StandardCPlusPlusModules.html) is great for understand what C++ modules are and what
problems they are supposed to solve.

Even after reading that document, it is hard to materialize a plan for compiling a project. For me The main difficulty was because the
modules depend on each other and need to be built in order as opposed to header files.

When compiling a project with header files, the build order doesn't matter at all, everything can be compiled in parallel.
If there is caching involved, It is possible to instruct the compiler to give a list of header dependencies for a '.cc/.cpp' file so
the cache can be invalidated if any depended-on header file was modified since last compile.

With modules, we have to have a strict dependency graph of the project so we can compile it.

### 3) Implementation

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

So I decided to use rust since I know how to write it and I know it fits my goals well enough.

Rest of this post will go over what parts that make up the build system and how they are implemented.

##### a) File IO and Spawning Sub-Processes

##### b) Caching

##### c) Running Sub-Commands

##### d) Error handling

##### e) Build Performance Profiling
