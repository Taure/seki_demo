-module(seki_demo_app).
-behaviour(application).

-export([start/2, prep_stop/1, stop/1]).

start(_StartType, _StartArgs) ->
    setup_rate_limiters(),
    setup_circuit_breakers(),
    setup_load_shedding(),
    setup_health(),
    seki_demo_sup:start_link().

%% OTP stops seki_demo before nova, so without this its tree is gone while Nova still
%% accepts requests. Only on node shutdown: `nova:drain/0` leaves the listeners
%% stopped, which would break a suite that stops and restarts seki_demo.
-spec prep_stop(term()) -> term().
prep_stop(State) ->
    case init:get_status() of
        {stopping, _} -> ok = nova:drain();
        _ -> ok
    end,
    State.

stop(_State) ->
    ok.

setup_rate_limiters() ->
    %% General API rate limit: 100 req/min per IP, sliding window
    ok = seki:new_limiter(api_limit, #{
        algorithm => sliding_window,
        limit => 100,
        window => timer:minutes(1)
    }),
    %% Strict auth rate limit: 5 req/min per IP, token bucket
    ok = seki:new_limiter(auth_limit, #{
        algorithm => token_bucket,
        limit => 5,
        window => timer:minutes(1),
        burst => 5
    }),
    %% GCRA-based limit for demo
    ok = seki:new_limiter(gcra_limit, #{
        algorithm => gcra,
        limit => 10,
        window => timer:seconds(10)
    }),
    %% Leaky bucket for demo
    ok = seki:new_limiter(leaky_limit, #{
        algorithm => leaky_bucket,
        limit => 10,
        window => timer:seconds(10)
    }).

setup_circuit_breakers() ->
    %% External API circuit breaker
    {ok, _} = seki:new_breaker(external_api, #{
        window_type => count,
        window_size => 10,
        failure_threshold => 50,
        slow_call_threshold => 80,
        slow_call_duration => 2000,
        wait_duration => 10000,
        half_open_requests => 3
    }),
    %% Database circuit breaker
    {ok, _} = seki:new_breaker(database, #{
        window_type => time,
        window_size => 30000,
        failure_threshold => 30,
        wait_duration => 15000,
        half_open_requests => 2
    }).

setup_load_shedding() ->
    {ok, _} = seki_shed:start_link(api_shed, #{
        max_in_flight => 50,
        target => 100,
        interval => 1000,
        p1_threshold => 90,
        p2_threshold => 80,
        p3_threshold => 70
    }).

setup_health() ->
    {ok, _} = seki_health:start_link(app_health, #{
        vm_checks => true,
        check_interval => 15000
    }),
    %% Register a custom check for the "external API"
    seki_health:register_check(
        app_health,
        external_api,
        fun() ->
            case seki:state(external_api) of
                closed -> {healthy, #{state => closed}};
                half_open -> {degraded, #{state => half_open}};
                open -> {unhealthy, #{state => open}}
            end
        end,
        #{critical => false}
    ).
