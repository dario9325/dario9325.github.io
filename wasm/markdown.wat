;; ============================================================================
;; wasm-santasoft — Pure WebAssembly (WAT) Markdown -> HTML parser
;; ============================================================================
;; Educational project for studying WebAssembly under the hood:
;;   - Explicit linear memory layout (static strings, input buffer, output buffer)
;;   - Passing UTF-8 strings between JavaScript and WebAssembly
;;   - Block-level parsing (headings, code blocks, lists, quotes, paragraphs, hr)
;;   - Inline parsing (code, bold, italic, links, images, escapes)
;;   - HTML escaping for XSS protection
;;
;; Build:
;;   wat2wasm wasm/markdown.wat -o wasm/markdown.wasm
;; Validate:
;;   wasm-validate wasm/markdown.wasm
;; ============================================================================

(module
  ;; 16 pages of 64 KiB = 1 MiB of linear memory shared with JS
  ;; Memory layout:
  ;;   0x00000 .. 0x00FFF (  4 KiB): static string literals (HTML tags & entities)
  ;;   0x01000 .. 0x40FFF (256 KiB): INPUT buffer  (UTF-8 Markdown from JS)
  ;;   0x41000 .. 0xFFFFF (764 KiB): OUTPUT buffer (UTF-8 HTML back to JS)
  (memory (export "memory") 16)

  ;; Memory layout constants
  (global $INPUT_PTR  i32 (i32.const 4096))    ;; 0x01000
  (global $INPUT_CAP  i32 (i32.const 262144))  ;; 256 KiB
  (global $OUTPUT_PTR i32 (i32.const 266240))  ;; 0x41000
  (global $OUTPUT_END i32 (i32.const 1048576)) ;; 1 MiB

  ;; Mutable parser state
  (global $out_pos (mut i32) (i32.const 266240))
  (global $in_p    (mut i32) (i32.const 0))
  (global $in_ul   (mut i32) (i32.const 0))
  (global $in_ol   (mut i32) (i32.const 0))
  (global $in_bq   (mut i32) (i32.const 0))

  ;; --------------------------------------------------------------------------
  ;; Static data segments (HTML tags and escape entities)
  ;; --------------------------------------------------------------------------
  (data (i32.const 0)   "&lt;")                  ;; len 4
  (data (i32.const 4)   "&gt;")                  ;; len 4
  (data (i32.const 8)   "&amp;")                 ;; len 5
  (data (i32.const 13)  "&quot;")                ;; len 6
  (data (i32.const 19)  "<p>")                   ;; len 3
  (data (i32.const 22)  "</p>\n")                ;; len 5
  (data (i32.const 27)  "<ul>\n")                ;; len 5
  (data (i32.const 32)  "</ul>\n")               ;; len 6
  (data (i32.const 38)  "<ol>\n")                ;; len 5
  (data (i32.const 43)  "</ol>\n")               ;; len 6
  (data (i32.const 49)  "<li>")                  ;; len 4
  (data (i32.const 53)  "</li>\n")               ;; len 6
  (data (i32.const 59)  "<blockquote><p>")       ;; len 15
  (data (i32.const 74)  "</p></blockquote>\n")   ;; len 18
  (data (i32.const 92)  "<br>")                  ;; len 4
  (data (i32.const 96)  "<hr>\n")                ;; len 5
  (data (i32.const 101) "<pre><code")            ;; len 10
  (data (i32.const 111) " class=\"language-")    ;; len 17
  (data (i32.const 128) "</code></pre>\n")       ;; len 14
  (data (i32.const 142) "<code>")                ;; len 6
  (data (i32.const 148) "</code>")               ;; len 7
  (data (i32.const 155) "<strong>")              ;; len 8
  (data (i32.const 163) "</strong>")             ;; len 9
  (data (i32.const 172) "<em>")                  ;; len 4
  (data (i32.const 176) "</em>")                 ;; len 5
  (data (i32.const 181) "<a href=\"")            ;; len 9
  (data (i32.const 190) "\">")                   ;; len 2
  (data (i32.const 192) "</a>")                  ;; len 4
  (data (i32.const 196) "<img src=\"")           ;; len 10
  (data (i32.const 206) "\" alt=\"")             ;; len 7
  (data (i32.const 213) "\" loading=\"lazy\">")  ;; len 17
  (data (i32.const 230) "<h")                    ;; len 2
  (data (i32.const 232) "</h")                   ;; len 3
  (data (i32.const 235) ">\n")                   ;; len 2
  (data (i32.const 237) "javascript:")           ;; len 11

  ;; --------------------------------------------------------------------------
  ;; Exported getters exposing the linear memory layout to JavaScript
  ;; --------------------------------------------------------------------------
  (func (export "get_input_ptr") (result i32)
    global.get $INPUT_PTR
  )

  (func (export "get_input_cap") (result i32)
    global.get $INPUT_CAP
  )

  (func (export "get_output_ptr") (result i32)
    global.get $OUTPUT_PTR
  )

  ;; --------------------------------------------------------------------------
  ;; Simple educational export: counts whitespace-delimited words in input
  ;; Used to estimate post reading time.
  ;; --------------------------------------------------------------------------
  (func (export "count_words") (param $len i32) (result i32)
    (local $i i32)
    (local $end i32)
    (local $c i32)
    (local $in_word i32)
    (local $words i32)

    ;; Bounds clamp against input buffer capacity
    (if (i32.gt_u (local.get $len) (global.get $INPUT_CAP))
      (then (local.set $len (global.get $INPUT_CAP)))
    )

    (local.set $i (global.get $INPUT_PTR))
    (local.set $end (i32.add (global.get $INPUT_PTR) (local.get $len)))

    (block $done
      (loop $scan
        (br_if $done (i32.ge_u (local.get $i) (local.get $end)))
        (local.set $c (i32.load8_u (local.get $i)))

        ;; Whitespace: ' ' (32), '\t' (9), '\n' (10), '\r' (13)
        (if (i32.or
              (i32.or (i32.eq (local.get $c) (i32.const 32))
                      (i32.eq (local.get $c) (i32.const 9)))
              (i32.or (i32.eq (local.get $c) (i32.const 10))
                      (i32.eq (local.get $c) (i32.const 13))))
          (then
            (local.set $in_word (i32.const 0))
          )
          (else
            (if (i32.eqz (local.get $in_word))
              (then
                (local.set $words (i32.add (local.get $words) (i32.const 1)))
                (local.set $in_word (i32.const 1))
              )
            )
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $scan)
      )
    )
    (local.get $words)
  )

  ;; --------------------------------------------------------------------------
  ;; Output buffer write helpers (with bounds checking)
  ;; --------------------------------------------------------------------------
  (func $emit_byte (param $b i32)
    (if (i32.lt_u (global.get $out_pos) (global.get $OUTPUT_END))
      (then
        (i32.store8 (global.get $out_pos) (local.get $b))
        (global.set $out_pos (i32.add (global.get $out_pos) (i32.const 1)))
      )
    )
  )

  (func $emit_slice (param $ptr i32) (param $len i32)
    (local $i i32)
    (block $done
      (loop $copy
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (call $emit_byte (i32.load8_u (i32.add (local.get $ptr) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $copy)
      )
    )
  )

  ;; Emits a byte with HTML escaping on special characters.
  ;; Multi-byte UTF-8 sequences (>= 0x80) pass through untouched.
  (func $emit_escaped_byte (param $b i32)
    (if (i32.eq (local.get $b) (i32.const 60)) ;; '<'
      (then (call $emit_slice (i32.const 0) (i32.const 4)) (return))
    )
    (if (i32.eq (local.get $b) (i32.const 62)) ;; '>'
      (then (call $emit_slice (i32.const 4) (i32.const 4)) (return))
    )
    (if (i32.eq (local.get $b) (i32.const 38)) ;; '&'
      (then (call $emit_slice (i32.const 8) (i32.const 5)) (return))
    )
    (if (i32.eq (local.get $b) (i32.const 34)) ;; '"'
      (then (call $emit_slice (i32.const 13) (i32.const 6)) (return))
    )
    (call $emit_byte (local.get $b))
  )

  (func $emit_escaped_range (param $start i32) (param $end i32)
    (local $i i32)
    (local.set $i (local.get $start))
    (block $done
      (loop $copy
        (br_if $done (i32.ge_u (local.get $i) (local.get $end)))
        (call $emit_escaped_byte (i32.load8_u (local.get $i)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $copy)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Block-closing helpers
  ;; --------------------------------------------------------------------------
  (func $close_p
    (if (global.get $in_p)
      (then
        (call $emit_slice (i32.const 22) (i32.const 5)) ;; "</p>\n"
        (global.set $in_p (i32.const 0))
      )
    )
  )

  (func $close_ul
    (if (global.get $in_ul)
      (then
        (call $emit_slice (i32.const 32) (i32.const 6)) ;; "</ul>\n"
        (global.set $in_ul (i32.const 0))
      )
    )
  )

  (func $close_ol
    (if (global.get $in_ol)
      (then
        (call $emit_slice (i32.const 43) (i32.const 6)) ;; "</ol>\n"
        (global.set $in_ol (i32.const 0))
      )
    )
  )

  (func $close_bq
    (if (global.get $in_bq)
      (then
        (call $emit_slice (i32.const 74) (i32.const 18)) ;; "</p></blockquote>\n"
        (global.set $in_bq (i32.const 0))
      )
    )
  )

  (func $close_all_blocks
    (call $close_p)
    (call $close_ul)
    (call $close_ol)
    (call $close_bq)
  )

  ;; --------------------------------------------------------------------------
  ;; Line and character scanning helpers
  ;; --------------------------------------------------------------------------
  (func $find_eol (param $pos i32) (param $end i32) (result i32)
    (block $found
      (loop $scan
        (br_if $found (i32.ge_u (local.get $pos) (local.get $end)))
        (br_if $found (i32.eq (i32.load8_u (local.get $pos)) (i32.const 10))) ;; '\n'
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (br $scan)
      )
    )
    (local.get $pos)
  )

  (func $trim_cr (param $start i32) (param $eol i32) (result i32)
    (if (i32.gt_u (local.get $eol) (local.get $start))
      (then
        (if (i32.eq (i32.load8_u (i32.sub (local.get $eol) (i32.const 1))) (i32.const 13))
          (then (return (i32.sub (local.get $eol) (i32.const 1))))
        )
      )
    )
    (local.get $eol)
  )

  (func $is_blank (param $start i32) (param $end i32) (result i32)
    (local $i i32)
    (local $c i32)
    (local.set $i (local.get $start))
    (block $done
      (loop $scan
        (br_if $done (i32.ge_u (local.get $i) (local.get $end)))
        (local.set $c (i32.load8_u (local.get $i)))
        (if (i32.and (i32.ne (local.get $c) (i32.const 32))
                     (i32.ne (local.get $c) (i32.const 9)))
          (then (return (i32.const 0)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $scan)
      )
    )
    (i32.const 1)
  )

  ;; Checks whether [pos, end) starts with 3 consecutive bytes equal to $ch
  (func $starts_with_3 (param $pos i32) (param $end i32) (param $ch i32) (result i32)
    (if (i32.lt_u (i32.sub (local.get $end) (local.get $pos)) (i32.const 3))
      (then (return (i32.const 0)))
    )
    (i32.and
      (i32.eq (i32.load8_u (local.get $pos)) (local.get $ch))
      (i32.and
        (i32.eq (i32.load8_u (i32.add (local.get $pos) (i32.const 1))) (local.get $ch))
        (i32.eq (i32.load8_u (i32.add (local.get $pos) (i32.const 2))) (local.get $ch))
      )
    )
  )

  ;; Checks whether the line is a horizontal rule (---, ***, ___)
  (func $is_hr (param $start i32) (param $end i32) (result i32)
    (local $i i32)
    (local $c i32)
    (local $marker i32)
    (local $count i32)

    (local.set $i (local.get $start))
    (block $done
      (loop $scan
        (br_if $done (i32.ge_u (local.get $i) (local.get $end)))
        (local.set $c (i32.load8_u (local.get $i)))
        (if (i32.ne (local.get $c) (i32.const 32)) ;; ignore spaces
          (then
            (if (i32.eqz (local.get $marker))
              (then
                ;; Accept only '-', '*', '_'
                (if (i32.or
                      (i32.eq (local.get $c) (i32.const 45))
                      (i32.or (i32.eq (local.get $c) (i32.const 42))
                              (i32.eq (local.get $c) (i32.const 95))))
                  (then (local.set $marker (local.get $c)))
                  (else (return (i32.const 0)))
                )
              )
              (else
                (if (i32.ne (local.get $c) (local.get $marker))
                  (then (return (i32.const 0)))
                )
              )
            )
            (local.set $count (i32.add (local.get $count) (i32.const 1)))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $scan)
      )
    )
    (i32.ge_u (local.get $count) (i32.const 3))
  )

  ;; Checks whether the line is an ordered list item ("1. ", "12. ", ...).
  ;; Returns pointer to item content, or 0 if not matched.
  (func $match_ol (param $start i32) (param $end i32) (result i32)
    (local $i i32)
    (local $c i32)
    (local $digits i32)

    (local.set $i (local.get $start))
    (block $digits_done
      (loop $scan_digits
        (br_if $digits_done (i32.ge_u (local.get $i) (local.get $end)))
        (local.set $c (i32.load8_u (local.get $i)))
        ;; '0' (48) .. '9' (57)
        (br_if $digits_done
          (i32.or (i32.lt_u (local.get $c) (i32.const 48))
                  (i32.gt_u (local.get $c) (i32.const 57))))
        (local.set $digits (i32.add (local.get $digits) (i32.const 1)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $scan_digits)
      )
    )

    ;; Must have at least 1 digit followed by '.' (46) and ' ' (32)
    (if (i32.and
          (i32.gt_u (local.get $digits) (i32.const 0))
          (i32.le_u (i32.add (local.get $i) (i32.const 2)) (local.get $end)))
      (then
        (if (i32.and
              (i32.eq (i32.load8_u (local.get $i)) (i32.const 46))
              (i32.eq (i32.load8_u (i32.add (local.get $i) (i32.const 1))) (i32.const 32)))
          (then (return (i32.add (local.get $i) (i32.const 2))))
        )
      )
    )
    (i32.const 0)
  )

  ;; Checks whether the line is an ATX heading ("# " .. "###### ").
  ;; Returns heading level (1..6), or 0 if not a heading.
  (func $match_heading (param $start i32) (param $end i32) (result i32)
    (local $i i32)
    (local $level i32)

    (local.set $i (local.get $start))
    (block $done
      (loop $scan
        (br_if $done (i32.ge_u (local.get $i) (local.get $end)))
        (br_if $done (i32.ne (i32.load8_u (local.get $i)) (i32.const 35))) ;; '#'
        (local.set $level (i32.add (local.get $level) (i32.const 1)))
        (br_if $done (i32.gt_u (local.get $level) (i32.const 6)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $scan)
      )
    )

    (if (i32.and
          (i32.ge_u (local.get $level) (i32.const 1))
          (i32.le_u (local.get $level) (i32.const 6)))
      (then
        (if (i32.and
              (i32.lt_u (local.get $i) (local.get $end))
              (i32.eq (i32.load8_u (local.get $i)) (i32.const 32))) ;; ' '
          (then (return (local.get $level)))
        )
      )
    )
    (i32.const 0)
  )

  ;; Checks whether a URL starts with "javascript:" (case-insensitive)
  (func $is_javascript_url (param $start i32) (param $end i32) (result i32)
    (local $i i32)
    (local $c i32)
    ;; Skip leading spaces
    (block $trimmed
      (loop $trim
        (br_if $trimmed (i32.ge_u (local.get $start) (local.get $end)))
        (br_if $trimmed (i32.ne (i32.load8_u (local.get $start)) (i32.const 32)))
        (local.set $start (i32.add (local.get $start) (i32.const 1)))
        (br $trim)
      )
    )
    (if (i32.lt_u (i32.sub (local.get $end) (local.get $start)) (i32.const 11))
      (then (return (i32.const 0)))
    )
    (block $mismatch
      (loop $cmp
        (br_if $mismatch (i32.ge_u (local.get $i) (i32.const 11)))
        (local.set $c (i32.load8_u (i32.add (local.get $start) (local.get $i))))
        ;; Convert 'A'..'Z' to lowercase
        (if (i32.and (i32.ge_u (local.get $c) (i32.const 65))
                     (i32.le_u (local.get $c) (i32.const 90)))
          (then (local.set $c (i32.add (local.get $c) (i32.const 32))))
        )
        (if (i32.ne (local.get $c) (i32.load8_u (i32.add (i32.const 237) (local.get $i))))
          (then (return (i32.const 0)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $cmp)
      )
    )
    (i32.const 1)
  )

  ;; Searches for byte $ch in [start, end); returns index or -1
  (func $find_char (param $start i32) (param $end i32) (param $ch i32) (result i32)
    (local $i i32)
    (local.set $i (local.get $start))
    (block $not_found
      (loop $scan
        (br_if $not_found (i32.ge_u (local.get $i) (local.get $end)))
        (if (i32.eq (i32.load8_u (local.get $i)) (local.get $ch))
          (then (return (local.get $i)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $scan)
      )
    )
    (i32.const -1)
  )

  ;; Searches for a consecutive pair ($ch, $ch) in [start, end)
  (func $find_double_char (param $start i32) (param $end i32) (param $ch i32) (result i32)
    (local $i i32)
    (local.set $i (local.get $start))
    (block $not_found
      (loop $scan
        (br_if $not_found (i32.ge_u (i32.add (local.get $i) (i32.const 1)) (local.get $end)))
        (if (i32.and
              (i32.eq (i32.load8_u (local.get $i)) (local.get $ch))
              (i32.eq (i32.load8_u (i32.add (local.get $i) (i32.const 1))) (local.get $ch)))
          (then (return (local.get $i)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $scan)
      )
    )
    (i32.const -1)
  )

  ;; Valid character for a fenced code block language identifier (a-zA-Z0-9_-)
  (func $is_lang_char (param $c i32) (result i32)
    (i32.or
      (i32.or
        (i32.and (i32.ge_u (local.get $c) (i32.const 97)) (i32.le_u (local.get $c) (i32.const 122)))
        (i32.and (i32.ge_u (local.get $c) (i32.const 65)) (i32.le_u (local.get $c) (i32.const 90)))
      )
      (i32.or
        (i32.and (i32.ge_u (local.get $c) (i32.const 48)) (i32.le_u (local.get $c) (i32.const 57)))
        (i32.or
          (i32.eq (local.get $c) (i32.const 45)) ;; '-'
          (i32.eq (local.get $c) (i32.const 95)) ;; '_'
        )
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; INLINE parser: `code`, **bold**, *italic*, ![alt](src), [text](url), \esc
  ;; --------------------------------------------------------------------------
  (func $parse_inline (param $start i32) (param $end i32)
    (local $i i32)
    (local $c i32)
    (local $close i32)
    (local $close_bracket i32)
    (local $close_paren i32)

    (local.set $i (local.get $start))
    (block $done
      (loop $step
        (br_if $done (i32.ge_u (local.get $i) (local.get $end)))
        (local.set $c (i32.load8_u (local.get $i)))

        ;; 1) Backslash escape: \* \[ \` etc.
        (if (i32.and
              (i32.eq (local.get $c) (i32.const 92)) ;; '\'
              (i32.lt_u (i32.add (local.get $i) (i32.const 1)) (local.get $end)))
          (then
            (call $emit_escaped_byte (i32.load8_u (i32.add (local.get $i) (i32.const 1))))
            (local.set $i (i32.add (local.get $i) (i32.const 2)))
            (br $step)
          )
        )

        ;; 2) Inline code: `...`
        (if (i32.eq (local.get $c) (i32.const 96)) ;; '`'
          (then
            (local.set $close (call $find_char (i32.add (local.get $i) (i32.const 1)) (local.get $end) (i32.const 96)))
            (if (i32.ne (local.get $close) (i32.const -1))
              (then
                (call $emit_slice (i32.const 142) (i32.const 6)) ;; "<code>"
                (call $emit_escaped_range (i32.add (local.get $i) (i32.const 1)) (local.get $close))
                (call $emit_slice (i32.const 148) (i32.const 7)) ;; "</code>"
                (local.set $i (i32.add (local.get $close) (i32.const 1)))
                (br $step)
              )
            )
          )
        )

        ;; 3) Bold **...** and italic *...*
        (if (i32.eq (local.get $c) (i32.const 42)) ;; '*'
          (then
            ;; Check **...**
            (if (i32.and
                  (i32.lt_u (i32.add (local.get $i) (i32.const 2)) (local.get $end))
                  (i32.eq (i32.load8_u (i32.add (local.get $i) (i32.const 1))) (i32.const 42)))
              (then
                (local.set $close (call $find_double_char (i32.add (local.get $i) (i32.const 2)) (local.get $end) (i32.const 42)))
                (if (i32.gt_s (local.get $close) (i32.add (local.get $i) (i32.const 2)))
                  (then
                    (call $emit_slice (i32.const 155) (i32.const 8)) ;; "<strong>"
                    (call $parse_inline (i32.add (local.get $i) (i32.const 2)) (local.get $close))
                    (call $emit_slice (i32.const 163) (i32.const 9)) ;; "</strong>"
                    (local.set $i (i32.add (local.get $close) (i32.const 2)))
                    (br $step)
                  )
                )
              )
              (else
                ;; Check *...* (not followed by space)
                (if (i32.and
                      (i32.lt_u (i32.add (local.get $i) (i32.const 1)) (local.get $end))
                      (i32.ne (i32.load8_u (i32.add (local.get $i) (i32.const 1))) (i32.const 32)))
                  (then
                    (local.set $close (call $find_char (i32.add (local.get $i) (i32.const 1)) (local.get $end) (i32.const 42)))
                    (if (i32.gt_s (local.get $close) (i32.add (local.get $i) (i32.const 1)))
                      (then
                        (call $emit_slice (i32.const 172) (i32.const 4)) ;; "<em>"
                        (call $parse_inline (i32.add (local.get $i) (i32.const 1)) (local.get $close))
                        (call $emit_slice (i32.const 176) (i32.const 5)) ;; "</em>"
                        (local.set $i (i32.add (local.get $close) (i32.const 1)))
                        (br $step)
                      )
                    )
                  )
                )
              )
            )
          )
        )

        ;; 4) Image: ![alt](src)
        (if (i32.and
              (i32.eq (local.get $c) (i32.const 33)) ;; '!'
              (i32.and
                (i32.lt_u (i32.add (local.get $i) (i32.const 1)) (local.get $end))
                (i32.eq (i32.load8_u (i32.add (local.get $i) (i32.const 1))) (i32.const 91)))) ;; '['
          (then
            (local.set $close_bracket (call $find_char (i32.add (local.get $i) (i32.const 2)) (local.get $end) (i32.const 93))) ;; ']'
            (if (i32.and
                  (i32.ne (local.get $close_bracket) (i32.const -1))
                  (i32.and
                    (i32.lt_u (i32.add (local.get $close_bracket) (i32.const 1)) (local.get $end))
                    (i32.eq (i32.load8_u (i32.add (local.get $close_bracket) (i32.const 1))) (i32.const 40)))) ;; '('
              (then
                (local.set $close_paren (call $find_char (i32.add (local.get $close_bracket) (i32.const 2)) (local.get $end) (i32.const 41))) ;; ')'
                (if (i32.ne (local.get $close_paren) (i32.const -1))
                  (then
                    (if (i32.eqz (call $is_javascript_url (i32.add (local.get $close_bracket) (i32.const 2)) (local.get $close_paren)))
                      (then
                        (call $emit_slice (i32.const 196) (i32.const 10)) ;; "<img src=\""
                        (call $emit_escaped_range (i32.add (local.get $close_bracket) (i32.const 2)) (local.get $close_paren))
                        (call $emit_slice (i32.const 206) (i32.const 7))  ;; "\" alt=\""
                        (call $emit_escaped_range (i32.add (local.get $i) (i32.const 2)) (local.get $close_bracket))
                        (call $emit_slice (i32.const 213) (i32.const 17)) ;; "\" loading=\"lazy\">"
                        (local.set $i (i32.add (local.get $close_paren) (i32.const 1)))
                        (br $step)
                      )
                    )
                  )
                )
              )
            )
          )
        )

        ;; 5) Link: [label](url)
        (if (i32.eq (local.get $c) (i32.const 91)) ;; '['
          (then
            (local.set $close_bracket (call $find_char (i32.add (local.get $i) (i32.const 1)) (local.get $end) (i32.const 93))) ;; ']'
            (if (i32.and
                  (i32.ne (local.get $close_bracket) (i32.const -1))
                  (i32.and
                    (i32.lt_u (i32.add (local.get $close_bracket) (i32.const 1)) (local.get $end))
                    (i32.eq (i32.load8_u (i32.add (local.get $close_bracket) (i32.const 1))) (i32.const 40)))) ;; '('
              (then
                (local.set $close_paren (call $find_char (i32.add (local.get $close_bracket) (i32.const 2)) (local.get $end) (i32.const 41))) ;; ')'
                (if (i32.ne (local.get $close_paren) (i32.const -1))
                  (then
                    (if (i32.eqz (call $is_javascript_url (i32.add (local.get $close_bracket) (i32.const 2)) (local.get $close_paren)))
                      (then
                        (call $emit_slice (i32.const 181) (i32.const 9))  ;; "<a href=\""
                        (call $emit_escaped_range (i32.add (local.get $close_bracket) (i32.const 2)) (local.get $close_paren))
                        (call $emit_slice (i32.const 190) (i32.const 2))  ;; "\">"
                        (call $parse_inline (i32.add (local.get $i) (i32.const 1)) (local.get $close_bracket))
                        (call $emit_slice (i32.const 192) (i32.const 4))  ;; "</a>"
                        (local.set $i (i32.add (local.get $close_paren) (i32.const 1)))
                        (br $step)
                      )
                    )
                  )
                )
              )
            )
          )
        )

        ;; Fallback: emit byte with HTML escaping
        (call $emit_escaped_byte (local.get $c))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $step)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Main exported entry point: parse(input_len) -> output_len
  ;; --------------------------------------------------------------------------
  (func (export "parse") (param $len i32) (result i32)
    (local $pos i32)
    (local $end i32)
    (local $eol i32)
    (local $line_end i32)
    (local $next i32)
    (local $heading_lvl i32)
    (local $ol_content i32)
    (local $lang_pos i32)
    (local $has_lang i32)
    (local $bq_start i32)

    ;; Bounds clamp on input size
    (if (i32.gt_u (local.get $len) (global.get $INPUT_CAP))
      (then (local.set $len (global.get $INPUT_CAP)))
    )

    ;; Reset global parser state
    (global.set $out_pos (global.get $OUTPUT_PTR))
    (global.set $in_p  (i32.const 0))
    (global.set $in_ul (i32.const 0))
    (global.set $in_ol (i32.const 0))
    (global.set $in_bq (i32.const 0))

    (local.set $pos (global.get $INPUT_PTR))
    (local.set $end (i32.add (global.get $INPUT_PTR) (local.get $len)))

    ;; Skip optional YAML frontmatter (--- ... ---) at the top of the document,
    ;; keeping .md files compatible with Roq / Jekyll / Hugo.
    (if (i32.lt_u (local.get $pos) (local.get $end))
      (then
        (local.set $eol (call $find_eol (local.get $pos) (local.get $end)))
        (local.set $line_end (call $trim_cr (local.get $pos) (local.get $eol)))
        (if (i32.and
              (i32.eq (i32.sub (local.get $line_end) (local.get $pos)) (i32.const 3))
              (call $starts_with_3 (local.get $pos) (local.get $line_end) (i32.const 45))) ;; "---"
          (then
            ;; Scan for closing "---" line
            (local.set $next
              (if (result i32) (i32.lt_u (local.get $eol) (local.get $end))
                (then (i32.add (local.get $eol) (i32.const 1)))
                (else (local.get $end))
              )
            )
            (block $fm_done
              (loop $fm_scan
                (br_if $fm_done (i32.ge_u (local.get $next) (local.get $end)))
                (local.set $eol (call $find_eol (local.get $next) (local.get $end)))
                (local.set $line_end (call $trim_cr (local.get $next) (local.get $eol)))
                (if (i32.and
                      (i32.eq (i32.sub (local.get $line_end) (local.get $next)) (i32.const 3))
                      (call $starts_with_3 (local.get $next) (local.get $line_end) (i32.const 45)))
                  (then
                    ;; Found closing delimiter: advance $pos to the next line
                    (local.set $pos
                      (if (result i32) (i32.lt_u (local.get $eol) (local.get $end))
                        (then (i32.add (local.get $eol) (i32.const 1)))
                        (else (local.get $end))
                      )
                    )
                    (br $fm_done)
                  )
                )
                (local.set $next
                  (if (result i32) (i32.lt_u (local.get $eol) (local.get $end))
                    (then (i32.add (local.get $eol) (i32.const 1)))
                    (else (local.get $end))
                  )
                )
                (br $fm_scan)
              )
            )
          )
        )
      )
    )

    ;; Main line-by-line loop
    (block $eof
      (loop $line_loop
        (br_if $eof (i32.ge_u (local.get $pos) (local.get $end)))

        (local.set $eol (call $find_eol (local.get $pos) (local.get $end)))
        (local.set $line_end (call $trim_cr (local.get $pos) (local.get $eol)))
        (local.set $next
          (if (result i32) (i32.lt_u (local.get $eol) (local.get $end))
            (then (i32.add (local.get $eol) (i32.const 1)))
            (else (local.get $end))
          )
        )

        ;; 1) Fenced code block delimited by ```
        (if (call $starts_with_3 (local.get $pos) (local.get $line_end) (i32.const 96)) ;; '`'
          (then
            (call $close_all_blocks)
            (call $emit_slice (i32.const 101) (i32.const 10)) ;; "<pre><code"

            ;; Extract optional language identifier (e.g. ```wat, ```java, ```js)
            (local.set $lang_pos (i32.add (local.get $pos) (i32.const 3)))
            (local.set $has_lang (i32.const 0))
            (block $lang_done
              (loop $lang_scan
                (br_if $lang_done (i32.ge_u (local.get $lang_pos) (local.get $line_end)))
                (br_if $lang_done (i32.eqz (call $is_lang_char (i32.load8_u (local.get $lang_pos)))))
                (if (i32.eqz (local.get $has_lang))
                  (then
                    (call $emit_slice (i32.const 111) (i32.const 17)) ;; " class=\"language-"
                    (local.set $has_lang (i32.const 1))
                  )
                )
                (call $emit_byte (i32.load8_u (local.get $lang_pos)))
                (local.set $lang_pos (i32.add (local.get $lang_pos) (i32.const 1)))
                (br $lang_scan)
              )
            )
            (if (local.get $has_lang)
              (then (call $emit_byte (i32.const 34))) ;; '"'
            )
            (call $emit_byte (i32.const 62)) ;; '>'

            ;; Read code lines until closing ```
            (local.set $pos (local.get $next))
            (block $code_done
              (loop $code_loop
                (br_if $code_done (i32.ge_u (local.get $pos) (local.get $end)))
                (local.set $eol (call $find_eol (local.get $pos) (local.get $end)))
                (local.set $line_end (call $trim_cr (local.get $pos) (local.get $eol)))
                (local.set $next
                  (if (result i32) (i32.lt_u (local.get $eol) (local.get $end))
                    (then (i32.add (local.get $eol) (i32.const 1)))
                    (else (local.get $end))
                  )
                )
                (if (call $starts_with_3 (local.get $pos) (local.get $line_end) (i32.const 96))
                  (then
                    (local.set $pos (local.get $next))
                    (br $code_done)
                  )
                )
                (call $emit_escaped_range (local.get $pos) (local.get $line_end))
                (call $emit_byte (i32.const 10)) ;; '\n'
                (local.set $pos (local.get $next))
                (br $code_loop)
              )
            )
            (call $emit_slice (i32.const 128) (i32.const 14)) ;; "</code></pre>\n"
            (br $line_loop)
          )
        )

        ;; 2) Blank line -> close open blocks
        (if (call $is_blank (local.get $pos) (local.get $line_end))
          (then
            (call $close_all_blocks)
            (local.set $pos (local.get $next))
            (br $line_loop)
          )
        )

        ;; 3) Heading (# .. ######)
        (local.set $heading_lvl (call $match_heading (local.get $pos) (local.get $line_end)))
        (if (local.get $heading_lvl)
          (then
            (call $close_all_blocks)
            (call $emit_slice (i32.const 230) (i32.const 2)) ;; "<h"
            (call $emit_byte (i32.add (i32.const 48) (local.get $heading_lvl))) ;; '1'..'6'
            (call $emit_byte (i32.const 62)) ;; '>'
            (call $parse_inline
              (i32.add (local.get $pos) (i32.add (local.get $heading_lvl) (i32.const 1)))
              (local.get $line_end))
            (call $emit_slice (i32.const 232) (i32.const 3)) ;; "</h"
            (call $emit_byte (i32.add (i32.const 48) (local.get $heading_lvl)))
            (call $emit_slice (i32.const 235) (i32.const 2)) ;; ">\n"
            (local.set $pos (local.get $next))
            (br $line_loop)
          )
        )

        ;; 4) Horizontal rule (---, ***, ___)
        (if (call $is_hr (local.get $pos) (local.get $line_end))
          (then
            (call $close_all_blocks)
            (call $emit_slice (i32.const 96) (i32.const 5)) ;; "<hr>\n"
            (local.set $pos (local.get $next))
            (br $line_loop)
          )
        )

        ;; 5) Blockquote (> ...)
        (if (i32.eq (i32.load8_u (local.get $pos)) (i32.const 62)) ;; '>'
          (then
            (call $close_p)
            (call $close_ul)
            (call $close_ol)
            (if (i32.eqz (global.get $in_bq))
              (then
                (call $emit_slice (i32.const 59) (i32.const 15)) ;; "<blockquote><p>"
                (global.set $in_bq (i32.const 1))
              )
              (else
                (call $emit_slice (i32.const 92) (i32.const 4)) ;; "<br>"
              )
            )
            (local.set $bq_start (i32.add (local.get $pos) (i32.const 1)))
            (if (i32.and
                  (i32.lt_u (local.get $bq_start) (local.get $line_end))
                  (i32.eq (i32.load8_u (local.get $bq_start)) (i32.const 32)))
              (then (local.set $bq_start (i32.add (local.get $bq_start) (i32.const 1))))
            )
            (call $parse_inline (local.get $bq_start) (local.get $line_end))
            (local.set $pos (local.get $next))
            (br $line_loop)
          )
        )

        ;; 6) Unordered list item ("- " or "* ")
        (if (i32.and
              (i32.ge_u (i32.sub (local.get $line_end) (local.get $pos)) (i32.const 2))
              (i32.and
                (i32.or (i32.eq (i32.load8_u (local.get $pos)) (i32.const 45))  ;; '-'
                        (i32.eq (i32.load8_u (local.get $pos)) (i32.const 42))) ;; '*'
                (i32.eq (i32.load8_u (i32.add (local.get $pos) (i32.const 1))) (i32.const 32))))
          (then
            (call $close_p)
            (call $close_ol)
            (call $close_bq)
            (if (i32.eqz (global.get $in_ul))
              (then
                (call $emit_slice (i32.const 27) (i32.const 5)) ;; "<ul>\n"
                (global.set $in_ul (i32.const 1))
              )
            )
            (call $emit_slice (i32.const 49) (i32.const 4)) ;; "<li>"
            (call $parse_inline (i32.add (local.get $pos) (i32.const 2)) (local.get $line_end))
            (call $emit_slice (i32.const 53) (i32.const 6)) ;; "</li>\n"
            (local.set $pos (local.get $next))
            (br $line_loop)
          )
        )

        ;; 7) Ordered list item ("1. ", "2. ", ...)
        (local.set $ol_content (call $match_ol (local.get $pos) (local.get $line_end)))
        (if (local.get $ol_content)
          (then
            (call $close_p)
            (call $close_ul)
            (call $close_bq)
            (if (i32.eqz (global.get $in_ol))
              (then
                (call $emit_slice (i32.const 38) (i32.const 5)) ;; "<ol>\n"
                (global.set $in_ol (i32.const 1))
              )
            )
            (call $emit_slice (i32.const 49) (i32.const 4)) ;; "<li>"
            (call $parse_inline (local.get $ol_content) (local.get $line_end))
            (call $emit_slice (i32.const 53) (i32.const 6)) ;; "</li>\n"
            (local.set $pos (local.get $next))
            (br $line_loop)
          )
        )

        ;; 8) Standard paragraph line
        (call $close_ul)
        (call $close_ol)
        (call $close_bq)
        (if (i32.eqz (global.get $in_p))
          (then
            (call $emit_slice (i32.const 19) (i32.const 3)) ;; "<p>"
            (global.set $in_p (i32.const 1))
          )
          (else
            (call $emit_byte (i32.const 32)) ;; space between contiguous lines
          )
        )
        (call $parse_inline (local.get $pos) (local.get $line_end))
        (local.set $pos (local.get $next))
        (br $line_loop)
      )
    )

    (call $close_all_blocks)

    ;; Return the number of bytes written to the output buffer
    (i32.sub (global.get $out_pos) (global.get $OUTPUT_PTR))
  )
)
