#!/bin/sh
# The module's object written by blaise-mir's own assembler (mir.encode.x86_64,
# mir.obj) against the one upstream's assembler writes from the same text:
# the same bytes, for every test program, for the compiler and for the
# standard library's tests (which bring the vector and AES routines), with
# the module written here (--mir-own) and with upstream's own text.
# A text the assembler does not know must be refused, not guessed.
set -u
cd "$(dirname "$0")/.."
ROOT=$(pwd)
MIR="$ROOT/target/blaise-mir"
UP="$ROOT/upstream/compiler"
SRC="$UP/src/main/pascal"
STD="$ROOT/upstream/stdlib/src/main/pascal"
SST="$ROOT/upstream/stdlib/src/test/pascal"
PRG="$ROOT/tests/programs"
export BLAISE_MIR_UPSTREAM="$UP/target/blaise"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
FAIL=0
SAME="the object is the one upstream's assembler writes"

ls "$PRG"/*.pas | xargs -P "$(nproc)" -I{} sh -c '
  p=$(basename {} .pas)
  "$0" --source {} --unit-path "$1" --unit-path "$2" --output $p.x --mir-own --mir-check-asm > $p.log 2>&1
  ' "$MIR" "$STD" "$PRG"
N=0
for f in "$PRG"/*.pas; do
  p=$(basename "$f" .pas)
  N=$((N + 1))
  if ! grep -q "$SAME" "$p.log"; then
    echo "FAIL encode: $p: $(grep 'assembler:\|blaise-mir:' "$p.log" | head -1 | cut -c1-200)"
    FAIL=1
  fi
done
[ $FAIL = 0 ] && echo "ok  encode: $N programs, the object is upstream's byte for byte"

"$MIR" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output cc.own --mir-own --mir-check-asm > cc.own.log 2>&1 &
"$MIR" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output cc.up --mir-check-asm > cc.up.log 2>&1 &
"$MIR" --source "$SST/testrunner.pas" --unit-path "$SST" --unit-path "$STD" --unit-path "$SRC" --output sr.own --mir-own --mir-check-asm > sr.own.log 2>&1 &
wait
for f in cc.own cc.up sr.own; do
  case $f in
    cc.own) WHAT="the compiler, module written here" ;;
    cc.up) WHAT="the compiler, upstream's text" ;;
    *) WHAT="the standard library's tests, module written here" ;;
  esac
  if grep -q "$SAME" "$f.log"; then
    echo "ok  encode: $WHAT: $(grep "$SAME" "$f.log" | sed 's/.*writes, //')"
  else
    echo "FAIL encode: $WHAT: $(grep 'assembler:\|blaise-mir:' "$f.log" | head -1 | cut -c1-200)"
    FAIL=1
  fi
done

# the runtime's units, each written here on its own (--mir-unit): they bring
# the hand-written assembly, the entry point and the AVX routines
RN=0
for f in "$SRC"/runtime.*.pas "$SRC"/rtl.platform*.pas; do
  u=$(basename "$f" .pas)
  case $u in
    *freebsd*|*macos*|*darwin*|*windows*|*arm64*|*kqueue*) continue ;;
  esac
  RN=$((RN + 1))
  if ! "$MIR" --mir-unit --source "$f" --unit-path "$SRC" --output "$u.o" --mir-check-asm > "$u.rlog" 2>&1 ||
     ! grep -q "$SAME" "$u.rlog"; then
    echo "FAIL encode: the runtime's $u: $(grep 'assembler:\|blaise-mir:' "$u.rlog" | head -1 | cut -c1-200)"
    FAIL=1
  fi
done
[ $FAIL = 0 ] && echo "ok  encode: $RN units of the runtime, each written here on its own, the object is upstream's assembler's"

# refused, with the line named
refuse() {
  printf '%s\n' "$2" > bad.s
  if "$MIR" --mir-assemble bad.s > bad.log 2>&1; then
    echo "FAIL encode: accepted: $2"
    FAIL=1
  elif ! grep -q "$1" bad.log; then
    echo "FAIL encode: $2: $(head -1 bad.log)"
    FAIL=1
  fi
}
refuse "line 1: unknown instruction frobq" "frobq %rax, %rbx"
refuse "line 2: unknown register %rzx" "$(printf 'ret\nmovq %%rzx, %%rax')"
refuse "unknown directive .frob" ".frob 1"
refuse "label defined twice: a" "$(printf 'a:\na:')"
refuse "movq: operands" "movq \$1, \$2"
refuse "ret takes no operand" "ret ret"
refuse "cannot read the end of" "pushq %rax %rbx"
refuse "a difference needs two labels" ".long a - b"
refuse "unknown section" ".section .weird"
refuse "vpxor: a vector register or memory, then two vector registers" "vpxor %rax, %ymm1, %ymm2"
[ $FAIL = 0 ] && echo "ok  encode: 10 texts the assembler does not know are refused"

# a text of forms the modules above do not all use
cat > forms.s <<'EOF'
.text
.globl f
.type f, @function
f:
	pushq %rbp
	pushq %r12
	pushq $5
	pushq $1000
	pushq 8(%rax)
	popq %r12
	movb $1, %sil
	movb %sil, %dil
	movb %al, (%r13)
	movb (%r12), %r9b
	movw $7, %ax
	movw %ax, 2(%rbx)
	movl $-1, 4(%rsp)
	movq $1, (%rax,%r9,8)
	movq 16(%rbp,%rcx,4), %r10
	movq %fs:0, %rax
	movq tv@tpoff(%rax), %rcx
	leaq d(%rip), %rdx
	movl $9, d+4(%rip)
	addq $1, d(%rip)
	cmpq $1000, d(%rip)
	testq $255, %rax
	testq $255, %rcx
	testl $1, 8(%rdx)
	xorl %r8d, %r8d
	andq $-16, %rsp
	addq $128, %rax
	addq $128, %rcx
	imulq %rcx
	imulq %rdx, %r9
	imulq $3, %rax, %rax
	imulq $300, %r11, %r11
	imulq 8(%rsp), %rax
	shlq $1, %rax
	shrq $3, %rax
	sarq %cl, %r14
	incq %rax
	decl 4(%rdi)
	negq %rax
	notl %ecx
	bswapq %r8
	lock cmpxchgq %rcx, (%rdi)
	lock xaddl %eax, (%rsi)
	xchgq %rax, %rbx
	movzbl %sil, %eax
	movzbq (%rax), %rcx
	movslq 4(%rax), %rdx
	movswq %ax, %rcx
	sete %sil
	setb %al
	cvtsi2sdq %rax, %xmm1
	cvttsd2si %xmm9, %r10
	movsd %xmm0, 8(%rsp)
	movsd c(%rip), %xmm12
	movapd %xmm1, %xmm0
	movq %xmm0, %rax
	movq %r9, %xmm10
	movd %xmm0, %eax
	sqrtsd %xmm1, %xmm1
	callq *%r11
	callq *16(%rax)
	callq g
	callq f
	jmp *%rax
	jmp *8(%rax,%rcx,8)
	jb f
	jmp far
	mov %rax, %rbx
	xor %eax, %eax
	lea 8(%rsp), %rdi
	call g
	endbr64
	vzeroupper
	vpxor %ymm3, %ymm3, %ymm3
	vpaddb %ymm2, %ymm3, %ymm3
	vpaddq %xmm9, %xmm1, %xmm12
	vpcmpgtb %ymm1, %ymm0, %ymm2
	vpabsb %ymm2, %ymm10
	vmovdqa c(%rip), %ymm1
	vmovdqu (%rdi,%rdx), %ymm0
	vmovdqu (%r8,%r9), %ymm8
	vpsllw $7, %ymm2, %ymm1
	vpsrlw $1, %ymm2, %ymm2
	vpshufd $78, %xmm3, %xmm4
	vextracti128 $1, %ymm3, %xmm4
	vmovd %xmm3, %eax
	vpsadbw %ymm4, %ymm3, %ymm3
	syscall
	ret
.section .rodata
c:
	.double 1.5
	.float 2.5
	.ascii "a\"b\\\n\101\x41"
	.byte 1, 2, 0xFF
	.word 513
	.fill 3, 2, 0x0102
	.p2align 3
	.quad f + 8
	.long c
	.long e - c
e:
.data
d:
	.quad 0
	.quad far
.section .tbss,"awT",@nobits
	.balign 8
tv:
	.skip 16
.section .note.GNU-stack,"",@progbits
EOF
if "$MIR" --mir-assemble forms.s > forms.log 2>&1 && grep -q "$SAME" forms.log; then
  echo "ok  encode: a text of 86 instruction forms and every data directive: $(sed 's/.*writes, //' forms.log)"
else
  echo "FAIL encode: forms: $(head -1 forms.log | cut -c1-200)"
  FAIL=1
fi
exit $FAIL
