#!/bin/sh

docker image rm vasp

docker build -t vasp .

docker images
