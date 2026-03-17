-module(seki_demo_sup).
-behaviour(supervisor).

-export([start_link/0]).
-export([init/1]).

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    SupFlags = #{strategy => one_for_one, intensity => 5, period => 10},
    Children = [
        #{
            id => api_bulkhead,
            start => {seki_bulkhead, start_link, [api_bulkhead, #{max_concurrent => 5}]}
        }
    ],
    {ok, {SupFlags, Children}}.
