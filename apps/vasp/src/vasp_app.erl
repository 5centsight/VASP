-module(vasp_app).

-behaviour(application).

-export([start/0, start/2, stop/1]).

-define(APP, vasp).

-spec start() -> ok | {error, term()}.
start() ->
    application:ensure_all_started(?APP).

start(_, _) ->
    station_db:start(),
    case vasp_sup:start_link() of
        {ok, Pid} ->
            {ok, Pid};
        Error ->
            Error
    end.

stop(_) ->
    ok.
