# localcoder

> A coding assistant that runs entirely on your Mac. No account, no API key,
> no internet after setup.

**Two ways to run it.** A normal Mac app you double-click, or a command line
tool if you prefer a terminal. Same engine, same model, same promise.

## The app

Download **[LocalCoder.dmg](https://github.com/jackbobddddd-eng/localcoder/releases/download/v1.0/LocalCoder.dmg)**, open it, drag
**LocalCoder** onto Applications, and double-click it.

Then it does everything itself:

1. Checks this is an Apple Silicon Mac with enough memory
2. Offers to install Ollama — one click, it asks for your password the way any
   installer does
3. Downloads the model once, with a progress bar (4.7 GB)
4. Opens a chat window: **Choose Folder…**, type a question, read the answer
5. If the answer contains files, **Save Files** writes them after showing you
   exactly which ones

No commands, no flags, no settings to find. If the first launch says macOS
cannot verify the app, that is because it is signed ad-hoc rather than with a
paid Apple developer certificate: right-click it, choose Open, then Open again.
Once only.

Build it yourself with `./make-app.sh` — needs nothing but the Xcode command
line tools, and produces both the `.app` and the `.dmg`.

## The command line tool

```sh
curl -fsSL https://raw.githubusercontent.com/jackbobddddd-eng/localcoder/main/install.sh | sh
localcoder
```

## What it actually is, honestly

It is not a from-scratch model. Training a model that writes real code takes
thousands of GPU-hours and a corpus of billions of lines; nobody does that in
an afternoon, and a small hand-written one would produce nonsense.

What it is instead: **a small, good model running locally through Ollama, with
a harness built around it that is designed for coding.** The harness is the part
that makes it useful — it reads your files, writes changes, runs your tests, and
keeps the model on a short leash so it cannot wander.

| Piece | What it does |
|---|---|
| Ollama | runs the model on Apple Silicon's GPU, ~4 GB RAM |
| `qwen2.5-coder:7b` | 7B parameters, strong at code for its size, 4.7 GB on disk |
| `localcoder` | the harness: file context, tool calls, test loop |

On an M5 with 16 GB this answers in about 20-40 tokens/second — fast enough to
be useful, slow enough that you read what it wrote.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/jackbobddddd-eng/localcoder/main/install.sh | sh
```

The installer:

1. checks this is Apple Silicon and you have 16 GB or more
2. installs Ollama (via Homebrew if present, else the official pkg)
3. pulls the model (4.7 GB, once)
4. puts `localcoder` on your PATH

Nothing else. No account, no key, no telemetry.

## Use

```sh
localcoder                     # chat about the current folder
localcoder ask "what does main.py do?"
localcoder edit src/app.py "add a timeout to every request"
localcoder test                # run the project's tests, then fix what fails
```

Inside the chat:

```
> read src/app.py
> add a --verbose flag to the argument parser
> run the tests
```

## Smaller and bigger

```sh
localcoder --model qwen2.5-coder:1.5b   # 1 GB, faster, dumber
localcoder --model qwen2.5-coder:14b    # 9 GB, better, needs 24 GB RAM
```

## What it will not do

- Reach the internet. After install it makes no outbound connection except to
  `localhost:11434`, where Ollama listens.
- Touch a file outside the folder you started it in.
- Run a command without asking, unless you pass `--yes`.

## Test

```sh
python3 tests/test-localcoder.py
```

19 checks, no model needed: that writes resolve inside the project and are
refused outside it, that `.env` / `id_rsa` / `*.pem` are never read or sent,
that context picks the relevant file, that file blocks parse, that the test
runner is detected per project type, and that the only host in the source is
`127.0.0.1:11434`.

## Licence

MIT.
