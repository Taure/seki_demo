-module(seki_demo_api_controller).

-export([
    rate_limit_demo/1,
    gcra_demo/1,
    leaky_demo/1,
    rate_limit_status/1,
    breaker_call/1,
    breaker_fail/1,
    breaker_slow/1,
    breaker_status/1,
    breaker_reset/1,
    bulkhead_call/1,
    bulkhead_status/1,
    retry_demo/1,
    hedge_demo/1,
    shed_status/1,
    deadline_demo/1,
    resilient_call/1,
    auth_login/1,
    health/1,
    liveness/1,
    readiness/1
]).

%%----------------------------------------------------------------------
%% Rate Limiting
%%----------------------------------------------------------------------

rate_limit_demo(#{req := Req}) ->
    Key = peer_key(Req),
    case seki:inspect(api_limit, Key) of
        {allow, #{remaining := R}} ->
            json_ok(#{<<"message">> => <<"Request allowed (sliding window)">>, <<"remaining">> => R});
        {deny, #{retry_after := Ms}} ->
            json_ok(#{<<"message">> => <<"Would be denied">>, <<"retry_after_ms">> => Ms})
    end.

gcra_demo(#{req := Req}) ->
    Key = peer_key(Req),
    case seki:check(gcra_limit, Key) of
        {allow, #{remaining := R}} ->
            json_ok(#{
                <<"algorithm">> => <<"gcra">>, <<"status">> => <<"allowed">>, <<"remaining">> => R
            });
        {deny, #{retry_after := Ms}} ->
            {json, 429, #{}, #{
                <<"algorithm">> => <<"gcra">>,
                <<"status">> => <<"denied">>,
                <<"retry_after_ms">> => Ms
            }}
    end.

leaky_demo(#{req := Req}) ->
    Key = peer_key(Req),
    case seki:check(leaky_limit, Key) of
        {allow, #{remaining := R}} ->
            json_ok(#{
                <<"algorithm">> => <<"leaky_bucket">>,
                <<"status">> => <<"allowed">>,
                <<"remaining">> => R
            });
        {deny, #{retry_after := Ms}} ->
            {json, 429, #{}, #{
                <<"algorithm">> => <<"leaky_bucket">>,
                <<"status">> => <<"denied">>,
                <<"retry_after_ms">> => Ms
            }}
    end.

rate_limit_status(_Req) ->
    json_ok(#{
        <<"limiters">> => #{
            <<"api_limit">> => <<"sliding_window, 100/min">>,
            <<"auth_limit">> => <<"token_bucket, 5/min burst 5">>,
            <<"gcra_limit">> => <<"gcra, 10/10s">>,
            <<"leaky_limit">> => <<"leaky_bucket, 10/10s">>
        }
    }).

%%----------------------------------------------------------------------
%% Circuit Breaker
%%----------------------------------------------------------------------

breaker_call(_Req) ->
    case
        seki:call(external_api, fun() ->
            timer:sleep(50 + rand:uniform(100)),
            #{
                <<"data">> => <<"response from external API">>,
                <<"timestamp">> => os:system_time(millisecond)
            }
        end)
    of
        {ok, Result} ->
            json_ok(#{<<"status">> => <<"ok">>, <<"result">> => Result});
        {error, circuit_open} ->
            {json, 503, #{}, #{
                <<"status">> => <<"circuit_open">>,
                <<"message">> => <<"External API circuit breaker is open">>
            }};
        {error, Reason} ->
            {json, 500, #{}, #{
                <<"status">> => <<"error">>,
                <<"reason">> => iolist_to_binary(io_lib:format("~p", [Reason]))
            }}
    end.

breaker_fail(_Req) ->
    seki:call(external_api, fun() -> {error, {http, 500, <<"Internal Server Error">>}} end),
    json_ok(#{
        <<"message">> => <<"Injected failure into external_api breaker">>,
        <<"state">> => atom_to_binary(seki:state(external_api))
    }).

breaker_slow(_Req) ->
    seki:call(external_api, fun() ->
        timer:sleep(3000),
        ok
    end),
    json_ok(#{
        <<"message">> => <<"Injected slow call (3s) into external_api breaker">>,
        <<"state">> => atom_to_binary(seki:state(external_api))
    }).

breaker_status(_Req) ->
    json_ok(#{
        <<"external_api">> => #{<<"state">> => atom_to_binary(seki:state(external_api))},
        <<"database">> => #{<<"state">> => atom_to_binary(seki:state(database))}
    }).

breaker_reset(_Req) ->
    seki:reset_breaker(external_api),
    seki:reset_breaker(database),
    json_ok(#{<<"message">> => <<"All breakers reset">>, <<"state">> => <<"closed">>}).

%%----------------------------------------------------------------------
%% Bulkhead
%%----------------------------------------------------------------------

bulkhead_call(#{req := Req}) ->
    Duration = binary_to_integer(cowboy_req:header(<<"x-work-duration">>, Req, <<"200">>)),
    case
        seki_bulkhead:call(api_bulkhead, fun() ->
            timer:sleep(Duration),
            #{<<"processed">> => true, <<"duration_ms">> => Duration}
        end)
    of
        {ok, Result} ->
            json_ok(#{<<"status">> => <<"ok">>, <<"result">> => Result});
        {error, bulkhead_full} ->
            {json, 503, #{}, #{
                <<"status">> => <<"bulkhead_full">>,
                <<"message">> => <<"Too many concurrent requests">>
            }}
    end.

bulkhead_status(_Req) ->
    #{current := C, max := M, available := A} = seki_bulkhead:status(api_bulkhead),
    json_ok(#{<<"current">> => C, <<"max">> => M, <<"available">> => A}).

%%----------------------------------------------------------------------
%% Retry
%%----------------------------------------------------------------------

retry_demo(_Req) ->
    Counter = counters:new(1, []),
    Result = seki_retry:run(
        retry_demo,
        fun() ->
            N = counters:get(Counter, 1),
            counters:add(Counter, 1, 1),
            case N < 2 of
                true -> {error, {attempt, N + 1, failed}};
                false -> #{<<"success">> => true, <<"attempt">> => N + 1}
            end
        end,
        #{
            max_attempts => 5,
            backoff => exponential,
            base_delay => 50,
            max_delay => 1000,
            jitter => full
        }
    ),
    Attempts = counters:get(Counter, 1),
    case Result of
        {ok, Data} ->
            json_ok(#{
                <<"status">> => <<"ok">>, <<"result">> => Data, <<"total_attempts">> => Attempts
            });
        {error, Reason} ->
            {json, 500, #{}, #{
                <<"status">> => <<"exhausted">>,
                <<"reason">> => iolist_to_binary(io_lib:format("~p", [Reason])),
                <<"total_attempts">> => Attempts
            }}
    end.

%%----------------------------------------------------------------------
%% Hedge
%%----------------------------------------------------------------------

hedge_demo(_Req) ->
    Start = os:system_time(millisecond),
    Counter = counters:new(1, []),
    Result = seki_hedge:race(
        fun() ->
            N = counters:get(Counter, 1),
            counters:add(Counter, 1, 1),
            case N of
                0 ->
                    timer:sleep(500),
                    #{<<"source">> => <<"primary">>, <<"slow">> => true};
                _ ->
                    timer:sleep(20),
                    #{<<"source">> => <<"backup">>, <<"fast">> => true}
            end
        end,
        #{delay => 100, max_extra => 1}
    ),
    Duration = os:system_time(millisecond) - Start,
    case Result of
        {ok, Data} ->
            json_ok(#{
                <<"status">> => <<"ok">>,
                <<"result">> => Data,
                <<"total_duration_ms">> => Duration,
                <<"hedged">> => Duration < 400
            });
        {error, Reason} ->
            {json, 500, #{}, #{<<"status">> => <<"error">>, <<"reason">> => atom_to_binary(Reason)}}
    end.

%%----------------------------------------------------------------------
%% Load Shedding
%%----------------------------------------------------------------------

shed_status(_Req) ->
    Status = seki_shed:status(api_shed),
    %% Convert to binary keys for JSON
    json_ok(maps:fold(fun(K, V, Acc) -> Acc#{atom_to_binary(K) => V} end, #{}, Status)).

%%----------------------------------------------------------------------
%% Deadline
%%----------------------------------------------------------------------

deadline_demo(_Req) ->
    Remaining = seki_deadline:time_remaining(),
    timer:sleep(50),
    RemainingAfter = seki_deadline:time_remaining(),
    case seki_deadline:check() of
        ok ->
            json_ok(#{
                <<"deadline_remaining_before_ms">> => format_remaining(Remaining),
                <<"deadline_remaining_after_ms">> => format_remaining(RemainingAfter),
                <<"status">> => <<"within_deadline">>
            });
        {error, deadline_exceeded} ->
            {json, 504, #{}, #{
                <<"status">> => <<"deadline_exceeded">>,
                <<"message">> => <<"Request exceeded deadline">>
            }}
    end.

%%----------------------------------------------------------------------
%% Combined Resilient Call
%%----------------------------------------------------------------------

resilient_call(_Req) ->
    case seki_deadline:check() of
        {error, deadline_exceeded} ->
            {json, 504, #{}, #{<<"error">> => <<"deadline_exceeded">>}};
        ok ->
            Result = seki_retry:run(
                resilient,
                fun() ->
                    seki:call(external_api, fun() ->
                        case rand:uniform(3) of
                            1 ->
                                {error, transient_failure};
                            _ ->
                                timer:sleep(30 + rand:uniform(70)),
                                #{
                                    <<"data">> => <<"resilient response">>,
                                    <<"time">> => os:system_time(millisecond)
                                }
                        end
                    end)
                end,
                #{
                    max_attempts => 3,
                    backoff => exponential,
                    base_delay => 100,
                    jitter => full,
                    retry_on => fun
                        ({ok, {error, _}}) -> true;
                        ({error, _}) -> true;
                        (_) -> false
                    end
                }
            ),
            case Result of
                {ok, {ok, Data}} ->
                    json_ok(#{<<"status">> => <<"ok">>, <<"result">> => Data});
                {ok, {error, circuit_open}} ->
                    {json, 503, #{}, #{<<"status">> => <<"circuit_open">>}};
                {error, _Reason} ->
                    {json, 500, #{}, #{<<"status">> => <<"failed_after_retries">>}}
            end
    end.

%%----------------------------------------------------------------------
%% Auth
%%----------------------------------------------------------------------

auth_login(_Req) ->
    json_ok(#{<<"message">> => <<"Login endpoint (rate limited to 5/min)">>}).

%%----------------------------------------------------------------------
%% Health
%%----------------------------------------------------------------------

health(_Req) ->
    #{health := Health, checks := Checks} = seki_health:check(app_health),
    Status =
        case Health of
            healthy -> 200;
            degraded -> 200;
            unhealthy -> 503
        end,
    ChecksJson = maps:fold(
        fun(Name, {H, Info}, Acc) ->
            Acc#{
                atom_to_binary(Name) => #{
                    <<"health">> => atom_to_binary(H),
                    <<"info">> => maps:fold(
                        fun(K, V, A) -> A#{atom_to_binary(K) => format_value(V)} end, #{}, Info
                    )
                }
            }
        end,
        #{},
        Checks
    ),
    {json, Status, #{}, #{<<"health">> => atom_to_binary(Health), <<"checks">> => ChecksJson}}.

liveness(_Req) ->
    case seki_health:liveness(app_health) of
        ok -> json_ok(#{<<"status">> => <<"ok">>});
        {error, _} -> {json, 503, #{}, #{<<"status">> => <<"unhealthy">>}}
    end.

readiness(_Req) ->
    case seki_health:readiness(app_health) of
        ok -> json_ok(#{<<"status">> => <<"ready">>});
        {error, _} -> {json, 503, #{}, #{<<"status">> => <<"not_ready">>}}
    end.

%%----------------------------------------------------------------------
%% Internal
%%----------------------------------------------------------------------

json_ok(Data) ->
    {json, 200, #{}, Data}.

peer_key(Req) ->
    {IP, _Port} = cowboy_req:peer(Req),
    list_to_binary(inet:ntoa(IP)).

format_remaining(infinity) -> <<"infinity">>;
format_remaining(Ms) -> Ms.

format_value(V) when is_atom(V) -> atom_to_binary(V);
format_value(V) when is_list(V) -> list_to_binary(io_lib:format("~p", [V]));
format_value(V) -> V.
