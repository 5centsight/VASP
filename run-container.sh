#!/bin/sh

docker run -it --rm --network=host vasp /bin/sh -c "rebar3 shell"