-module(seki_demo_app_tests).

-include_lib("eunit/include/eunit.hrl").

prep_stop_outside_shutdown_test() ->
    ?assertEqual(state, seki_demo_app:prep_stop(state)).
