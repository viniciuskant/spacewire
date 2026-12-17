PROJ_ROOT:=../..
SIM_ROOT:=$(PROJ_ROOT)/sim
SEED?=1
IHP_V=/pdk/ihp/ihp130/ixc013g2ng_stdcell/verilog/ixc013g2ng_stdcell.v
# +TEST= picks the test; messages above VERBOSITY (LOW|MEDIUM|HIGH) are not printed
VERBOSITY?=LOW
# extra plusargs for simv, e.g. PLUSARGS=+RMAP_CRC_MSB_FIRST
PLUSARGS?=
VCS_ARGS:=-full64 -sverilog -timescale=1ns/1ps -debug_access+all -kdb
SIM_ARGS=+TEST=$(TEST) +VERBOSITY=$(VERBOSITY) +ntb_random_seed=$(SEED) $(PLUSARGS)

# build once, then run any codec test: make codec TEST=codec_smoke_test
codec: TEST?=codec_smoke_test
codec:
	mkdir -p work/codec && cd work && vcs $(VCS_ARGS) -top codec_top -F ../$(SIM_ROOT)/codec.f $(IHP_V) \
		-Mdir=codec/csrc -o codec/simv -l codec_compile.log
	cd work && ./codec/simv $(SIM_ARGS) -l codec_$(TEST)_run.log

# one build per port count: make router N_PORTS=4 TEST=router_link_up_test
N_PORTS?=4
ROUTER_DIR=router_n$(N_PORTS)
router: TEST?=router_link_up_test
router:
	mkdir -p work/$(ROUTER_DIR) && cd work && vcs $(VCS_ARGS) +define+N_PORTS=$(N_PORTS) -top router_top \
		-F ../$(SIM_ROOT)/router.f $(IHP_V) -Mdir=$(ROUTER_DIR)/csrc -o $(ROUTER_DIR)/simv -l $(ROUTER_DIR)_compile.log
	cd work && ./$(ROUTER_DIR)/simv $(SIM_ARGS) -l $(ROUTER_DIR)_$(TEST)_run.log

clean:
	rm -rf work

.PHONY: codec router clean
