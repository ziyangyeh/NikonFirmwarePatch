// Z8 C 3.11: write a Flexible Color NP3 file into C1-C9 over PTP.
//
// SetPicCtrlData (0x90CD) gains param2 = 2:
//   param1  201..209 (C1..C9)
//   param2  2: the data phase is a complete NP3 file
//   param3  0 photo bank, 1 movie bank
//   param4  length of the NP3 file in bytes
// Stock param2 values 0 and 1 run the stock code unchanged.
//
// The NP3 file goes through the camera's own parser, and the result is saved
// with the same three calls as "Manage Picture Control > Load/save >
// Copy to camera": tone curve, base record, Flexible Color block.
//
// No writable globals are added; everything lives on the stack.

    .text

// Data buffer of the current PTP transaction (after the container header).
#define ptp_data            original_407defe4
#define param_count         original_4034aed8   // (container, min, max)
#define ptp_respond         original_407df0d4   // (container, code, 0, 0, 0)
#define memcpy_             original_4127a900
#define memset_             original_4127ab40
#define file_to_stream      original_410ae940   // (path, stream, buffer)
#define np3_parse           original_410adc64   // (path, out[0x158], buffer)
#define mutex_lock          original_40d2c674
#define mutex_unlock        original_40d2c660
#define base_of             original_410aaaf0
#define slot_photo          original_408123b0
#define slot_movie          original_408124ec
#define busy_begin          original_407e5b50
#define busy_end            original_407e5b54
#define edit_begin          original_40fa78dc
#define slot_changed        original_407f2dc8
#define save_curve          original_403f9c08   // (slot, curve[0x242])
#define save_record         original_403f9e88   // (slot, record[0x158])
#define save_flexible       original_403f96c4   // (slot, record + 0x12c)

#define CONTAINER_4PARAMS   0x1c
#define NP3_FORMAT          2
#define NP3_MIN             12
#define NP3_MAX             0x1000
#define CURVE_BYTES         0x242
#define RECORD_BYTES        0x158
#define RECORD_BASE         0x110
#define RECORD_FLEXIBLE     0x12c
#define BASE_FLEXIBLE       0x20

#define RC_OK               0x2001
#define RC_GENERAL_ERROR    0x2002
#define RC_ACCESS_DENIED    0x200f
#define RC_INVALID_PARAM    0x201d

.macro load64 reg, a, b, c, d
    movz    \reg, #\a
    movk    \reg, #\b, lsl #16
    movk    \reg, #\c, lsl #32
    movk    \reg, #\d, lsl #48
.endm

// "Path" handed to np3_parse to mean "the file is already in memory".
// First byte is zero, so no real path starts like this.
.macro load_magic reg
    load64  \reg, 0x4500, 0x004d, 0x504e, 0x5033
.endm

// ---------------------------------------------------------------------------
// Replaces the stock parameter count check "(container, min 2, max 3)". An NP3
// request has a fourth parameter; all others keep the stock limit.
    .global np3_count
np3_count:
    ldr     w9, [x19, #0x10]
    cmp     w9, #NP3_FORMAT
    b.ne    1f
    mov     w2, #4
1:  b       param_count

// ---------------------------------------------------------------------------
// Replaces "ldr w8, [x19, #0x10]" in the stock prepare step. For an NP3 request
// the stock parameter and camera-state checks see param2 = 0 (C slots only).
    .global np3_param2
np3_param2:
    ldr     w8, [x19, #0x10]
    cmp     w8, #NP3_FORMAT
    b.ne    1f
    ldr     w9, [x19]
    cmp     w9, #CONTAINER_4PARAMS
    b.lo    1f
    mov     w8, wzr
1:  ret

// ---------------------------------------------------------------------------
// Replaces the two "bl ptp_data" calls that start stock payload validation.
// All stock state checks have passed. Stock requests continue there; an NP3
// request is checked here and leaves the prepare function directly.
    .global np3_stage
np3_stage:
    ldr     w9, [x19, #0x10]
    cmp     w9, #NP3_FORMAT
    b.eq    0f
    b       ptp_data
0:  stp     x29, x30, [sp, #-16]!
    bl      ptp_data
    ldr     w1, [x19, #0x18]
    bl      np3_walk
    ldp     x29, x30, [sp], #16
    cbnz    w0, 1f
    mov     x0, x19
    mov     w1, #RC_ACCESS_DENIED
    mov     w2, wzr
    mov     x3, xzr
    mov     w4, wzr
    bl      ptp_respond
    mov     w0, wzr
    b       2f
1:  mov     w0, #1
2:  // Epilogue of the stock prepare function (0x407f1dac).
    ldp     x19, x30, [sp, #0x20]
    ldp     x21, x20, [sp, #0x10]
    ldp     x23, x22, [sp], #0x30
    ret

// ---------------------------------------------------------------------------
// (x0 = data, w1 = length) -> w0 = 1 if the TLV records fill the length
// exactly, optionally ending in the four zero bytes that camera-written files
// have; x1 = tone curve record (tag 2) or 0. Leaf function.
read_be32:                              // (x9 = pointer) -> w10; uses w11
    ldrb    w10, [x9]
    ldrb    w11, [x9, #1]
    orr     w10, w11, w10, lsl #8
    ldrb    w11, [x9, #2]
    orr     w10, w11, w10, lsl #8
    ldrb    w11, [x9, #3]
    orr     w10, w11, w10, lsl #8
    ret

    .global np3_walk
np3_walk:
    mov     x15, x30
    mov     x12, x0                     // data
    mov     w13, w1                     // length
    mov     x14, xzr                    // curve
    cmp     w13, #NP3_MIN
    b.lo    9f
    cmp     w13, #NP3_MAX
    b.hi    9f
    mov     x9, x12
    bl      read_be32
    movz    w11, #0x5000                // "NCP\0"
    movk    w11, #0x4e43, lsl #16
    cmp     w10, w11
    b.ne    9f
    mov     w16, #4                     // position
1:  cmp     w16, w13
    b.eq    8f
    sub     w17, w13, w16               // bytes left
    add     x9, x12, x16
    cmp     w17, #4
    b.ne    3f
    bl      read_be32
    cbz     w10, 8f
    b       9f
3:  cmp     w17, #8
    b.lo    9f
    bl      read_be32
    mov     w7, w10                     // tag
    add     x9, x9, #4
    bl      read_be32                   // record length
    sub     w17, w17, #8
    cmp     w10, w17
    b.hi    9f
    cmp     w7, #2
    b.ne    2f
    cmp     w10, #CURVE_BYTES
    b.ne    9f
    add     x14, x9, #4
2:  add     w16, w16, #8
    add     w16, w16, w10
    b       1b
8:  mov     w0, #1
    mov     x1, x14
    ret     x15
9:  mov     w0, wzr
    mov     x1, xzr
    ret     x15

// ---------------------------------------------------------------------------
// Replaces the parser's "bl file_to_stream".
    .global np3_stream
np3_stream:
    ldr     x9, [x0]
    load_magic x10
    cmp     x9, x10
    b.eq    1f
    b       file_to_stream
1:  ldr     w9, [x0, #8]                // length
    str     x2, [x1]                    // stream = {data, length, position 0}
    stp     w9, wzr, [x1, #8]
    mov     w0, #1
    ret

// ---------------------------------------------------------------------------
// Replaces the first instruction of the stock execute step (0x407f25d8).
    .global np3_execute
np3_execute:
    ldr     w9, [x1, #0x10]
    cmp     w9, #NP3_FORMAT
    b.ne    1f
    ldr     w9, [x1]
    cmp     w9, #CONTAINER_4PARAMS
    b.hs    np3_write
1:  stp     x25, x24, [sp, #-0x40]!     // displaced instruction
    b       original_407f25dc

// Frame: [0x00] parser "path", [0x10] record, [0x170] curve.
#define F_DESC      0x00
#define F_RECORD    0x10
#define F_CURVE     0x170
#define F_SIZE      0x3c0

np3_write:
    stp     x29, x30, [sp, #-0x60]!
    stp     x19, x20, [sp, #0x10]
    stp     x21, x22, [sp, #0x20]
    stp     x23, x24, [sp, #0x30]
    stp     x25, x26, [sp, #0x40]
    sub     sp, sp, #F_SIZE
    mov     x19, x1                     // PTP command container
    mov     w25, #RC_ACCESS_DENIED

    bl      ptp_data
    mov     x20, x0                     // NP3 bytes
    ldr     w22, [x19, #0x18]           // length
    mov     w1, w22
    bl      np3_walk
    cbz     w0, np3_done
    mov     x23, x1                     // curve record or 0

    mov     w25, #RC_INVALID_PARAM
    ldr     w0, [x19, #0xc]
    ldr     w9, [x19, #0x14]
    cmp     w9, #1
    b.eq    1f
    bl      slot_photo
    b       2f
1:  bl      slot_movie
2:  mov     w21, w0                     // internal slot number
    cmn     w21, #1
    b.eq    np3_done

    // Parse. The parser's scratch area is shared with the card file list,
    // so take that list's mutex and clear the scratch first: its "all tags
    // seen" mask must not carry over from an earlier file.
    mov     w25, #RC_ACCESS_DENIED
    load64  x24, 0x27c0, 0x0470, 0x000a, 0x0000
    mov     x0, x24
    bl      mutex_lock
    load64  x0, 0x80d0, 0x0471, 0x000a, 0x0000
    mov     w1, wzr
    mov     w2, #0x80
    bl      memset_
    load_magic x9
    str     x9, [sp, #F_DESC]
    str     w22, [sp, #F_DESC + 8]
    add     x0, sp, #F_DESC
    add     x1, sp, #F_RECORD
    mov     x2, x20
    bl      np3_parse
    mov     w26, w0
    mov     x0, x24
    bl      mutex_unlock
    tbz     w26, #0, np3_done

    ldrh    w0, [sp, #F_RECORD + RECORD_BASE]
    bl      base_of
    cmp     w0, #BASE_FLEXIBLE
    b.ne    np3_done

    // Tone curve: header as is, the 257 points are big-endian in the file.
    // A file without one saves a zeroed curve, as the menu does.
    add     x0, sp, #F_CURVE
    mov     w1, wzr
    mov     w2, #CURVE_BYTES
    bl      memset_
    cbz     x23, 4f
    add     x0, sp, #F_CURVE
    mov     x1, x23
    mov     w2, #CURVE_BYTES
    bl      memcpy_
    add     x9, sp, #F_CURVE
    mov     w10, #0x40
3:  ldrh    w11, [x9, x10]
    rev16   w11, w11
    strh    w11, [x9, x10]
    add     w10, w10, #2
    cmp     w10, #CURVE_BYTES
    b.lo    3b
4:
    mov     w0, wzr
    bl      busy_begin
    bl      edit_begin
    mov     w0, w21
    add     x1, sp, #F_CURVE
    bl      save_curve
    and     w26, w0, #1
    mov     w0, w21
    add     x1, sp, #F_RECORD
    bl      save_record
    and     w26, w26, w0
    mov     w0, w21
    add     x1, sp, #F_RECORD + RECORD_FLEXIBLE
    bl      save_flexible
    and     w26, w26, w0
    mov     w0, w21
    bl      slot_changed
    bl      busy_end
    mov     w25, #RC_OK
    tbnz    w26, #0, np3_done
    mov     w25, #RC_GENERAL_ERROR

np3_done:
    mov     x0, x19
    mov     w1, w25
    mov     w2, wzr
    mov     x3, xzr
    mov     w4, wzr
    bl      ptp_respond
    mov     w9, #RC_OK
    cmp     w25, w9
    cset    w0, eq
    add     sp, sp, #F_SIZE
    ldp     x25, x26, [sp, #0x40]
    ldp     x23, x24, [sp, #0x30]
    ldp     x21, x22, [sp, #0x20]
    ldp     x19, x20, [sp, #0x10]
    ldp     x29, x30, [sp], #0x60
    ret
