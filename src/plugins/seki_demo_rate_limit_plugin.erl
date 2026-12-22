-module(seki_demo_rate_limit_plugin).
-behaviour(nova_plugin).

-export([pre_request/4, post_request/4, plugin_info/0]).

pre_request(Req, _Env, Opts, State) ->
    Limiter = maps:get(limiter, Opts, api_limit),
    {IP, _Port} = cowboy_req:peer(Req),
    Key = list_to_binary(inet:ntoa(IP)),
    case seki:check(Limiter, Key) of
        {allow, #{remaining := Remaining}} ->
            Req2 = cowboy_req:set_resp_header(
                <<"x-ratelimit-remaining">>, integer_to_binary(Remaining), Req
            ),
            {ok, Req2, State};
        {deny, #{retry_after := Ms}} ->
            Body = json:encode(#{
                <<"error">> => <<"rate_limited">>,
                <<"retry_after_ms">> => Ms
            }),
            Req2 = cowboy_req:set_resp_header(
                <<"retry-after">>, integer_to_binary(Ms div 1000 + 1), Req
            ),
            {stop, {reply, 429, #{<<"content-type">> => <<"application/json">>}, Body}, Req2, State}
    end.

post_request(Req, _Env, _Opts, State) ->
    {ok, Req, State}.

plugin_info() ->
    #{
        title => <<"Seki Rate Limit">>,
        version => <<"0.1.0">>,
        url => <<"https://github.com/Taure/seki_demo">>,
        authors => [],
        description => <<"Rate limiting via Seki">>,
        options => [{limiter, <<"Seki limiter name">>}]
    }.
