-module(seki_demo_deadline_plugin).
-behaviour(nova_plugin).

-export([pre_request/4, post_request/4, plugin_info/0]).

pre_request(Req, _Env, Opts, State) ->
    DefaultTimeout = maps:get(timeout, Opts, 30000),
    case cowboy_req:header(<<"x-deadline-remaining">>, Req) of
        undefined ->
            seki_deadline:set(DefaultTimeout),
            {ok, Req, State};
        Value ->
            case seki_deadline:from_header(Value) of
                ok ->
                    {ok, Req, State};
                {error, _} ->
                    seki_deadline:set(DefaultTimeout),
                    {ok, Req, State}
            end
    end.

post_request(Req, _Env, _Opts, State) ->
    seki_deadline:clear(),
    {ok, Req, State}.

plugin_info() ->
    #{
        title => <<"Seki Deadline">>,
        version => <<"0.1.0">>,
        url => <<"https://github.com/Taure/seki_demo">>,
        authors => [],
        description => <<"Request deadline propagation via Seki">>,
        options => [{timeout, <<"Default timeout ms">>}]
    }.
