function ralph () {
    local count=$1
    local escape_phrase=$2

    # Validate required arguments
    if [[ -z "$count" || -z "$escape_phrase" ]]; then
        echo "Usage: ralph <count> <escape_phrase> [--timeout <secs>] [--local] [claude_args...]"
        echo "  count         - Number of iterations to run"
        echo "  escape_phrase - Phrase to detect in output to stop early"
        return 1
    fi

    local timeout_secs=600
    local run_local=0
    local docker_compose_file=~/git/claude-container/docker-compose.yml

    # Default to local mode if docker-compose.yml doesn't exist
    if [[ ! -f "$docker_compose_file" ]]; then
        run_local=1
    fi
    local i
    local prompt
    local output
    local exit_code
    local claude_args=()
    local job_pid
    local interrupt_count=0
    local stream="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/stream.jq"

    shift 2

    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case $1 in
            --timeout)
                timeout_secs=$2
                shift 2
                ;;
            --local)
                run_local=1
                shift
                ;;
            *)
                claude_args+=("$1")
                shift
                ;;
        esac
    done

    # Read multiline prompt from stdin
    prompt=$(/usr/bin/cat)
    output=$(mktemp)

    # Cleanup function - single ctrl-c waits, double ctrl-c kills
    _ralph_cleanup() {
        ((interrupt_count++))
        if [[ $interrupt_count -eq 1 ]]; then
            echo ""
            echo "Ctrl-C received. Will exit after current job completes. Press Ctrl-C again to kill now."
        else
            echo ""
            echo "Killing current job..."
            if [[ -n "$job_pid" ]] && kill -0 "$job_pid" 2>/dev/null; then
                kill -TERM "$job_pid" 2>/dev/null
                # Also stop any running containers from this compose (if using docker)
                if [[ $run_local -eq 0 ]]; then
                    docker compose -f "$docker_compose_file" stop -t 1 2>/dev/null
                fi
            fi
        fi
    }

    trap '_ralph_cleanup' INT TERM

    # Display mode
    if [[ $run_local -eq 1 ]]; then
        echo "Running in local mode"
    else
        echo "Running in container mode"
    fi

    for ((i=1;i<=$count;++i))
    do
        [[ $interrupt_count -ge 1 ]] && break

        echo "------------------------------------------------------------"
        echo "Iteration $i / $count"
        echo ""

        if [[ $run_local -eq 1 ]]; then
            echo $prompt | timeout $timeout_secs claude -p --dangerously-skip-permissions --output-format stream-json --verbose "${claude_args[@]}" 2>&1 | tee $output | jq --unbuffered -Rrf "$stream" &
        else
            echo $prompt | timeout $timeout_secs docker compose -f "$docker_compose_file" run --rm -T claude claude -p --dangerously-skip-permissions --output-format stream-json --verbose "${claude_args[@]}" 2>&1 | tee $output | jq --unbuffered -Rrf "$stream" &
        fi
        job_pid=$!

        # Wait for job, re-waiting if interrupted by single ctrl-c (graceful shutdown)
        while true; do
            wait $job_pid 2>/dev/null
            exit_code=$?

            # If process finished, break out of wait loop
            if ! kill -0 "$job_pid" 2>/dev/null; then
                break
            fi

            # Process still running - if double ctrl-c, it will be killed by trap
            # If single ctrl-c, keep waiting
            if [[ $interrupt_count -ge 2 ]]; then
                break
            fi
        done
        job_pid=

        [[ $interrupt_count -ge 1 ]] && break

        if [[ $exit_code -eq 124 ]]; then
            echo "Timeout reached (${timeout_secs}s), continuing to next iteration."
            continue
        fi

        if [[ -n "$escape_phrase" ]] && grep -q "$escape_phrase" "$output"; then
            echo "Escape phrase detected, stopping."
            break
        fi
        echo ""
    done

    trap - INT TERM

    rm -f $output
}
