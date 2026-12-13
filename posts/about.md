# About `wasm-santasoft`

This is a lightweight **zero-build static blog** designed for publishing software development notes on **GitHub Pages** while exploring **WebAssembly** from the ground up.

## How it is built

- **No frontend framework and no bundler**: just plain HTML, CSS, and standard ES modules.
- **Pure WebAssembly Markdown parser (`wasm/markdown.wat`)**: compiled into `wasm/markdown.wasm` with `wat2wasm`, with zero external dependencies.
- **YAML frontmatter support**: `.md` files with `--- ... ---` headers (like Quarkus Roq, Hugo, or Jekyll) work out of the box, including optional same-name cover images.

## What you can explore here

1. Browse articles on the [Home](#/) page and filter them by tag.
2. Test the parser live and inspect the WAT source code in the [Wasm Playground](#/playground).
3. Edit `wasm/markdown.wat`, recompile it with `wat2wasm`, and run `node tests/test-wasm.mjs` to verify your changes.

# About me

My name is Dario, I'm a **technology enthusiast** and a **passionate gamer**.

I play with my **Debian distribution** since 2000, where possible I like to unleash all my potential at work with Linux, Debian right now.

I'm a **Java developer** and I like to know and try all the libraries and projects around this programming language. My favourite IDE is [Apache NetBeans](https://netbeans.apache.org/) (try it!). I started in 2005 a local Java User Group in Padova, Italy, [JugPadova](http://www.jugpadova.it).

Sometimes I use Windows only for games! I like **Grand Theft Auto**, **Red Dead Redemption**, **Dead By Daylight** and **BattleField 6/RedSec**.

You can reach me via email on **dario \[dot\] santamaria \[at\] proton \[dot\] me**.
