# RunKleeJob.cmake — script-mode launcher for one KLEE job of ${NAME}_klee.
#
# Invoked as:
#   cmake -DCMD_FILE=<file> [-DJOB=<k>] [-DSEED_SLICE=<sec>] [-DLOG_FILE=<file>] -P RunKleeJob.cmake
#
# CMD_FILE holds one argument per line (KLEE command, flags, bitcode). Every
# "@JOB@" placeholder is replaced by JOB before execution.
#
# When LOG_FILE is empty (the single-job case), KLEE runs in the foreground on
# the terminal. When LOG_FILE is set (parallel jobs), all output of the job is
# written to LOG_FILE.
#
# SEED_SLICE 0 runs the job as one KLEE process. SEED_SLICE N > 0 runs the job's
# --seed-dir one seed at a time instead, in name order, each alone in its own
# KLEE process (--seed-file) for at most N seconds, until the job's --max-time
# is spent. A seed whose states all end sooner hands its time to the next:
#
#   one process:  [seed 1 | seed 2 | ... | seed 90, one instruction each in turn]
#   slices:       [seed 1, N s] [seed 2, N s] [seed 3, N s] ...
#
# Side by side, a seed whose symbolic bytes keep the solver busy stalls every
# other seed of its process. Each slice writes to --output-dir/slices/<i>; its
# tests then move to --output-dir, numbered on from the slice before, and its
# info is appended to --output-dir/info, so the job's output reads as one run.
#
# A symbolic run is a campaign: it ends when it exhausts --max-time, and the
# watchdog then force-halts any blocked STP query, which makes KLEE exit
# non-zero or get killed. That is not a build failure, so exit codes are only
# reported; SummarizeKleeFindings.cmake fails the build if no job started.

cmake_minimum_required(VERSION 3.20)

if(NOT DEFINED CMD_FILE OR NOT EXISTS "${CMD_FILE}")
    message(FATAL_ERROR "RunKleeJob.cmake: CMD_FILE='${CMD_FILE}' not found")
endif()
if(NOT DEFINED JOB)
    set(JOB 0)
endif()
if(NOT DEFINED SEED_SLICE)
    set(SEED_SLICE 0)
endif()
if(NOT DEFINED LOG_FILE)
    set(LOG_FILE "")
endif()

# STP recurses deeply on long TLV walks; raise the stack limit when prlimit is
# available and permitted (containers may cap the hard limit).
find_program(_PRLIMIT prlimit)
set(_run_prefix "")
if(_PRLIMIT)
    execute_process(
        COMMAND "${_PRLIMIT}" --stack=unlimited -- "${CMAKE_COMMAND}" -E true
        RESULT_VARIABLE _prlimit_rc
        OUTPUT_QUIET
        ERROR_QUIET
    )
    if(_prlimit_rc EQUAL 0)
        set(_run_prefix "${_PRLIMIT}" "--stack=unlimited" "--")
    endif()
endif()

file(STRINGS "${CMD_FILE}" _raw_lines)
set(_cmd "")
foreach(_line IN LISTS _raw_lines)
    string(REPLACE "@JOB@" "${JOB}" _arg "${_line}")
    list(APPEND _cmd "${_arg}")
endforeach()

if(LOG_FILE)
    get_filename_component(_log_dir "${LOG_FILE}" DIRECTORY)
    if(_log_dir)
        file(MAKE_DIRECTORY "${_log_dir}")
    endif()
    file(WRITE "${LOG_FILE}" "")
endif()

function(_klee_log msg)
    if(LOG_FILE)
        file(APPEND "${LOG_FILE}" "${msg}\n")
    else()
        message(STATUS "${msg}")
    endif()
endfunction()

function(_run_one out_rc)
    if(LOG_FILE)
        execute_process(
            COMMAND ${_run_prefix} ${ARGN}
            RESULT_VARIABLE _rc
            OUTPUT_FILE "${LOG_FILE}"
            ERROR_FILE "${LOG_FILE}"
        )
    else()
        execute_process(
            COMMAND ${_run_prefix} ${ARGN}
            RESULT_VARIABLE _rc
        )
    endif()
    set(${out_rc} "${_rc}" PARENT_SCOPE)
endfunction()

function(_run_sliced)
    set(_args ${ARGN})
    list(LENGTH _args _argc)
    set(_io -1)
    set(_is -1)
    set(_it -1)
    set(_i 0)
    while(_i LESS _argc)
        list(GET _args ${_i} _tok)
        if(_tok MATCHES "^--output-dir=")
            set(_io ${_i})
        elseif(_tok MATCHES "^--seed-dir=")
            set(_is ${_i})
        elseif(_tok MATCHES "^--max-time=")
            set(_it ${_i})
        endif()
        math(EXPR _i "${_i} + 1")
    endwhile()

    if(_io LESS 0 OR _is LESS 0 OR _it LESS 0)
        _klee_log("[absolution] seed slices need --output-dir, --seed-dir and --max-time; running one process")
        _run_one(_rc ${_args})
        if(LOG_FILE)
            message(STATUS "[absolution] KLEE job ${JOB} ended (rc=${_rc})")
        else()
            message(STATUS "[absolution] KLEE ended (rc=${_rc}); a watchdog kill/timeout is a normal end for a symbolic campaign.")
        endif()
        return()
    endif()

    list(GET _args ${_io} _tok_o)
    list(GET _args ${_is} _tok_s)
    list(GET _args ${_it} _tok_t)
    string(REGEX REPLACE "^--output-dir=" "" _job_out "${_tok_o}")
    string(REGEX REPLACE "^--seed-dir=" "" _seeds_dir "${_tok_s}")
    string(REGEX REPLACE "^--max-time=" "" _total "${_tok_t}")

    file(MAKE_DIRECTORY "${_job_out}/slices")
    file(GLOB _seeds "${_seeds_dir}/*.ktest")
    list(SORT _seeds)

    # A slice shorter than this spends most of it loading the bitcode.
    set(_min_slice 10)
    string(TIMESTAMP _start "%s" UTC)
    set(_base 0)
    set(_n 0)

    foreach(_seed IN LISTS _seeds)
        string(TIMESTAMP _now "%s" UTC)
        math(EXPR _left "${_total} - (${_now} - ${_start})")
        if(_left LESS _min_slice)
            break()
        endif()
        if(_left LESS SEED_SLICE)
            set(_t "${_left}")
        else()
            set(_t "${SEED_SLICE}")
        endif()

        set(_dir "${_job_out}/slices/${_n}")
        get_filename_component(_seed_name "${_seed}" NAME)
        _klee_log("[absolution] seed ${_n}: ${_seed_name}, ${_t}s")

        set(_slice_cmd "")
        set(_j 0)
        while(_j LESS _argc)
            if(_j EQUAL _io)
                list(APPEND _slice_cmd "--output-dir=${_dir}")
            elseif(_j EQUAL _is)
                list(APPEND _slice_cmd "--seed-file=${_seed}")
            elseif(_j EQUAL _it)
                list(APPEND _slice_cmd "--max-time=${_t}")
            else()
                list(GET _args ${_j} _tok)
                list(APPEND _slice_cmd "${_tok}")
            endif()
            math(EXPR _j "${_j} + 1")
        endwhile()

        if(LOG_FILE)
            set(_slice_log "${_job_out}/slices/${_n}.log")
            execute_process(
                COMMAND ${_run_prefix} ${_slice_cmd}
                RESULT_VARIABLE _rc
                OUTPUT_FILE "${_slice_log}"
                ERROR_FILE "${_slice_log}"
            )
            if(EXISTS "${_slice_log}")
                file(READ "${_slice_log}" _slice_out)
                file(APPEND "${LOG_FILE}" "${_slice_out}")
                file(REMOVE "${_slice_log}")
            endif()
        else()
            execute_process(
                COMMAND ${_run_prefix} ${_slice_cmd}
                RESULT_VARIABLE _rc
            )
        endif()
        _klee_log("[absolution] seed ${_n} ended (rc=${_rc})")

        set(_max 0)
        file(GLOB _files "${_dir}/test[0-9][0-9][0-9][0-9][0-9][0-9].*")
        list(SORT _files)
        foreach(_f IN LISTS _files)
            get_filename_component(_b "${_f}" NAME)
            string(SUBSTRING "${_b}" 4 6 _num_str)
            string(SUBSTRING "${_b}" 10 -1 _ext)
            string(REGEX REPLACE "^0+([0-9]+)$" "\\1" _num "${_num_str}")
            if(_num GREATER _max)
                set(_max "${_num}")
            endif()
            math(EXPR _new_num "${_base} + ${_num}")
            string(LENGTH "${_new_num}" _len)
            while(_len LESS 6)
                set(_new_num "0${_new_num}")
                string(LENGTH "${_new_num}" _len)
            endwhile()
            file(RENAME "${_f}" "${_job_out}/test${_new_num}${_ext}")
        endforeach()
        math(EXPR _base "${_base} + ${_max}")

        if(EXISTS "${_dir}/info")
            file(READ "${_dir}/info" _info_txt)
            file(APPEND "${_job_out}/info" "== seed ${_n}: ${_seed}\n${_info_txt}")
        endif()
        file(REMOVE "${_dir}/assembly.ll" "${_dir}/run.istats")
        math(EXPR _n "${_n} + 1")
    endforeach()

    _klee_log("[absolution] ${_n} seed(s) run one at a time, ${_base} test(s) in ${_job_out}")
    if(LOG_FILE)
        message(STATUS "[absolution] KLEE job ${JOB} ended (${_n} seed(s), ${_base} test(s))")
    else()
        message(STATUS "[absolution] KLEE ended; a watchdog kill/timeout is a normal end for a symbolic campaign.")
    endif()
endfunction()

if(SEED_SLICE GREATER 0)
    _run_sliced(${_cmd})
else()
    _run_one(_rc ${_cmd})
    if(LOG_FILE)
        message(STATUS "[absolution] KLEE job ${JOB} ended (rc=${_rc})")
    else()
        message(STATUS "[absolution] KLEE ended (rc=${_rc}); a watchdog kill/timeout is a normal end for a symbolic campaign.")
    endif()
endif()
