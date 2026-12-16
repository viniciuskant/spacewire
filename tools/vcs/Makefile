PROJ_ROOT:=../..
SIM_ROOT:=$(PROJ_ROOT)/sim
SEED?=1
IHP_V=/pdk/ihp/ihp130/ixc013g2ng_stdcell/verilog/ixc013g2ng_stdcell.v
UVM_VERBOSITY?=UVM_LOW
# uvm-ieee-2020: same UVM release the Verilator flow compiles (1800.2-2020)
VCS_ARGS:=-full64 -sverilog -ntb_opts uvm-ieee-2020 -timescale=1ns/1ps -debug_access+all -kdb
# extra plusargs for simv, e.g. PLUSARGS=+RMAP_CRC_MSB_FIRST
PLUSARGS?=
SIM_ARGS:=+ntb_random_seed=$(SEED) +UVM_VERBOSITY=$(UVM_VERBOSITY) +UVM_NO_RELNOTES $(PLUSARGS)

# $(1): test name, $(2): top module, $(3): filelist
define run_test
	mkdir -p work/$(1) && cd work && vcs $(VCS_ARGS) -top $(2) -F ../$(SIM_ROOT)/$(3) \
		-Mdir=$(1)/csrc -o $(1)/simv -l $(1)_compile.log
	cd work && ./$(1)/simv +UVM_TESTNAME=$(1) $(SIM_ARGS) -l $(1)_run.log
endef

selftest:
	$(call run_test,spw_selftest_test,tb_top,selftest.f)

host_selftest:
	$(call run_test,host_selftest_test,host_selftest_top,host_selftest.f)

# build once, then run any codec test: make codec TEST=codec_smoke_test
codec: TEST?=codec_smoke_test
codec:
	mkdir -p work/codec && cd work && vcs $(VCS_ARGS) -top codec_top -F ../$(SIM_ROOT)/codec.f $(IHP_V) \
		-Mdir=codec/csrc -o codec/simv -l codec_compile.log
	cd work && ./codec/simv +UVM_TESTNAME=$(TEST) $(SIM_ARGS) -l $(TEST)_run.log

# router bench, plain SystemVerilog (no UVM). One build per port count:
#   make router N_PORTS=4 TEST=router_link_up_test VERBOSITY=LOW
N_PORTS?=4
VERBOSITY?=LOW
ROUTER_DIR=router_n$(N_PORTS)
ROUTER_VCS_ARGS:=-full64 -sverilog -timescale=1ns/1ps -debug_access+all -kdb +define+N_PORTS=$(N_PORTS)
router: TEST?=router_link_up_test
router:
	mkdir -p work/$(ROUTER_DIR) && cd work && vcs $(ROUTER_VCS_ARGS) -top router_top \
		-F ../$(SIM_ROOT)/router.f $(IHP_V) -Mdir=$(ROUTER_DIR)/csrc -o $(ROUTER_DIR)/simv -l $(ROUTER_DIR)_compile.log
	cd work && ./$(ROUTER_DIR)/simv +TEST=$(TEST) +VERBOSITY=$(VERBOSITY) +ntb_random_seed=$(SEED) $(PLUSARGS) \
		-l $(ROUTER_DIR)_$(TEST)_run.log

# the UVM version of the router bench, kept to compare results while it is retired
ROUTER_UVM_DIR=router_uvm_n$(N_PORTS)
router_uvm: TEST?=router_link_up_test
router_uvm:
	mkdir -p work/$(ROUTER_UVM_DIR) && cd work && vcs $(VCS_ARGS) +define+N_PORTS=$(N_PORTS) -top router_top \
		-F ../$(SIM_ROOT)/router_uvm.f $(IHP_V) -Mdir=$(ROUTER_UVM_DIR)/csrc -o $(ROUTER_UVM_DIR)/simv -l $(ROUTER_UVM_DIR)_compile.log
	cd work && ./$(ROUTER_UVM_DIR)/simv +UVM_TESTNAME=$(TEST) $(SIM_ARGS) -l $(ROUTER_UVM_DIR)_$(TEST)_run.log

clean:
	rm -rf work

.PHONY: selftest host_selftest codec router router_uvm clean
