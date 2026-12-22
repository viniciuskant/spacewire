PROJ_ROOT:=../..
SIM_ROOT:=$(PROJ_ROOT)/sim
SEED?=1
IHP_V=/pdk/ihp/ihp130/ixc013g2ng_stdcell/verilog/ixc013g2ng_stdcell.v
# +TEST= picks the test; messages above VERBOSITY (LOW|MEDIUM|HIGH) are not printed
VERBOSITY?=LOW
# extra plusargs for simv, e.g. PLUSARGS=+RUN_US=20000 for a longer router_random_test
PLUSARGS?=
VCS_ARGS:=-full64 -sverilog -timescale=1ns/1ps -debug_access+all -kdb
SIM_ARGS=+TEST=$(TEST) +VERBOSITY=$(VERBOSITY) +ntb_random_seed=$(SEED) $(PLUSARGS)

# COV=1 adds code coverage and names each run in the coverage database, so
# the runs of a build merge (make cov_report). Functional coverage is always
# printed at the end of a router run.
COV?=0
CM:=line+cond+fsm+tgl+branch+assert
COV_BUILD=$(if $(filter 1,$(COV)),-cm $(CM),)
COV_RUN=$(if $(filter 1,$(COV)),-cm $(CM) -cm_name $(TEST)_s$(SEED),)

# SAIF=1 (on build and run) writes the DUT's switching activity, from every
# link in Run to the end of the test, to work/router_n<N>_<test>.saif for
# power estimation in synthesis
SAIF?=0
SAIF_BUILD=$(if $(filter 1,$(SAIF)),+define+SAIF +memcbk -lca,)
SAIF_RUN=$(if $(filter 1,$(SAIF)),+SAIF_FILE=$(ROUTER_DIR)_$(TEST).saif,)

# build once, then run any codec test: make codec TEST=codec_smoke_test
codec: TEST?=codec_smoke_test
codec:
	mkdir -p work/codec && cd work && vcs $(VCS_ARGS) -top codec_top -F ../$(SIM_ROOT)/codec.f $(IHP_V) \
		-Mdir=codec/csrc -o codec/simv -l codec_compile.log
	cd work && ./codec/simv $(SIM_ARGS) -l codec_$(TEST)_run.log

# one build per port count: make router N_PORTS=4 TEST=router_link_up_test
N_PORTS?=4
ROUTER_DIR=router_n$(N_PORTS)
router: router_build router_run

router_build:
	mkdir -p work/$(ROUTER_DIR) && cd work && vcs $(VCS_ARGS) $(COV_BUILD) $(SAIF_BUILD) +define+N_PORTS=$(N_PORTS) -top router_top \
		-F ../$(SIM_ROOT)/router.f $(IHP_V) -Mdir=$(ROUTER_DIR)/csrc -o $(ROUTER_DIR)/simv -l $(ROUTER_DIR)_compile.log

router_run: TEST?=router_link_up_test
router_run:
	cd work && ./$(ROUTER_DIR)/simv $(SIM_ARGS) $(COV_RUN) $(SAIF_RUN) -l $(ROUTER_DIR)_$(TEST)_run.log

# every router test at every port count, then the requirement table:
# make regress NS="2 4 31" SEED=1
ROUTER_TESTS:=router_link_up_test router_reg_reset_test router_reg_access_test \
	router_path_test router_logical_test router_discard_test \
	router_tc_test router_link_drop_test router_port_error_test router_run_div_test \
	router_hotspot_test router_random_test
NS?=2 4 31
regress:
	@for n in $(NS); do \
		$(MAKE) --no-print-directory router_build N_PORTS=$$n || exit 1; \
		for t in $(ROUTER_TESTS); do \
			$(MAKE) --no-print-directory router_run N_PORTS=$$n TEST=$$t; \
		done; \
	done
	$(MAKE) --no-print-directory req_table

# requirement table over every router run log in work/
req_table:
	python3 req_table.py --spec $(PROJ_ROOT)/docs/internal/spec.adoc work/router_n*_*_run.log

# merged coverage of the runs of one build (needs COV=1 on build and runs)
cov_report:
	urg -dir work/$(ROUTER_DIR)/simv.vdb -report work/$(ROUTER_DIR)_cov

clean:
	rm -rf work

.PHONY: codec router router_build router_run regress req_table cov_report clean
