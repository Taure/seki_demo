-module(seki_demo_router).
-behaviour(nova_router).

-export([routes/1]).

routes(_Environment) ->
    [
        %% API routes — rate limited
        #{
            prefix => "/api",
            security => false,
            plugins => [
                {pre_request, seki_demo_rate_limit_plugin, #{limiter => api_limit}},
                {pre_request, seki_demo_deadline_plugin, #{timeout => 5000}}
            ],
            routes => [
                %% Rate limiting demos
                {"/rate-limit/sliding", fun seki_demo_api_controller:rate_limit_demo/1,
                    #{methods => [get]}},
                {"/rate-limit/gcra", fun seki_demo_api_controller:gcra_demo/1,
                    #{methods => [get]}},
                {"/rate-limit/leaky", fun seki_demo_api_controller:leaky_demo/1,
                    #{methods => [get]}},
                {"/rate-limit/status", fun seki_demo_api_controller:rate_limit_status/1,
                    #{methods => [get]}},

                %% Circuit breaker demos
                {"/breaker/call", fun seki_demo_api_controller:breaker_call/1,
                    #{methods => [get]}},
                {"/breaker/fail", fun seki_demo_api_controller:breaker_fail/1,
                    #{methods => [post]}},
                {"/breaker/slow", fun seki_demo_api_controller:breaker_slow/1,
                    #{methods => [post]}},
                {"/breaker/status", fun seki_demo_api_controller:breaker_status/1,
                    #{methods => [get]}},
                {"/breaker/reset", fun seki_demo_api_controller:breaker_reset/1,
                    #{methods => [post]}},

                %% Bulkhead demo
                {"/bulkhead/call", fun seki_demo_api_controller:bulkhead_call/1,
                    #{methods => [get]}},
                {"/bulkhead/status", fun seki_demo_api_controller:bulkhead_status/1,
                    #{methods => [get]}},

                %% Retry demo
                {"/retry", fun seki_demo_api_controller:retry_demo/1,
                    #{methods => [get]}},

                %% Hedge demo
                {"/hedge", fun seki_demo_api_controller:hedge_demo/1,
                    #{methods => [get]}},

                %% Load shedding
                {"/shed/status", fun seki_demo_api_controller:shed_status/1,
                    #{methods => [get]}},

                %% Deadline
                {"/deadline", fun seki_demo_api_controller:deadline_demo/1,
                    #{methods => [get]}},

                %% Combined: rate limit + breaker + retry
                {"/resilient", fun seki_demo_api_controller:resilient_call/1,
                    #{methods => [get]}}
            ]
        },

        %% Auth routes — strict rate limiting
        #{
            prefix => "/auth",
            security => false,
            plugins => [
                {pre_request, seki_demo_rate_limit_plugin, #{limiter => auth_limit}}
            ],
            routes => [
                {"/login", fun seki_demo_api_controller:auth_login/1,
                    #{methods => [post]}}
            ]
        },

        %% Health endpoints — no rate limiting
        #{
            prefix => "",
            security => false,
            routes => [
                {"/health", fun seki_demo_api_controller:health/1, #{methods => [get]}},
                {"/health/live", fun seki_demo_api_controller:liveness/1, #{methods => [get]}},
                {"/health/ready", fun seki_demo_api_controller:readiness/1, #{methods => [get]}},
                {"/", fun seki_demo_main_controller:index/1, #{methods => [get]}}
            ]
        }
    ].
